from datetime import date, datetime, timedelta, timezone
from uuid import UUID, uuid4

import httpx
import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from sqlmodel import Session, select

from app.api.deps import get_current_user
from app.api.routes.sync import sync_exchange
from app.core.config import settings
from app.db.session import get_session
from app.main import create_app
from app.models.attachment import Attachment
from app.models.payment_instance import PaymentInstance
from app.models.service_account import ServiceAccount
from app.models.service_exception import ServiceException
from app.models.service_version import ServiceVersion
from app.models.sync_device import SyncDevice
from app.models.sync_external_id import SyncExternalId
from app.models.user import User
from app.models.user_entitlement import UserEntitlement
from app.schemas.sync import SyncExchangeRequest
from app.tests.test_sync_bootstrap import USER_ID, _bootstrap_payload

BASE = datetime(2026, 7, 6, 12, tzinfo=timezone.utc)


@pytest.fixture
def client(session: Session):
    app = create_app()
    app.dependency_overrides[get_session] = lambda: session
    app.dependency_overrides[get_current_user] = lambda: session.get(User, USER_ID)
    session.add(UserEntitlement(user_id=USER_ID, plan="premium", status="active"))
    session.commit()
    with TestClient(app) as client:
        yield client


def exchange(client: TestClient, services=None, payments=None):
    response = client.post("/sync/exchange", json={
        "device_id": "phone", "services": services or [], "payments": payments or [],
    })
    assert response.status_code == 200, response.text
    return response.json()


def initial(client):
    payload = _bootstrap_payload().model_dump(mode="json", exclude_unset=True)
    result = exchange(client, payload["services"], payload["payments"])
    service, payment = result["services"][0], result["payments"][0]
    assert payment["service_account_id"] == service["id"]
    assert result["conflicts"] == []
    return service, payment


def edit(record, notes, hours):
    return {**record, "notes": notes, "base_modified_at": record["last_modified_at"],
            "last_modified_at": (BASE + timedelta(hours=hours)).isoformat()}


def test_exchange_combines_disjoint_edits_and_guards_manual_choices(client):
    service, payment = initial(client)
    web = exchange(client, [edit(service, "web", 1)])
    data = exchange(client, payments=[edit(payment, "phone", 2)])
    assert not data["conflicts"]
    assert data["services"][0]["notes"] == "web"
    assert data["payments"][0]["notes"] == "phone"

    service = web["services"][0]
    payment = data["payments"][0]
    exchange(client, [edit(service, "web2", 3)], [edit(payment, "web3", 6)])
    local_service = edit(service, "phone2", 4)
    local_payment = edit(payment, "phone3", 5)
    both = exchange(client, [local_service], [local_payment])
    assert {row["entity_type"] for row in both["conflicts"]} == {"service", "payment"}
    assert both["services"][0]["notes"] == "web2"
    assert both["payments"][0]["notes"] == "web3"

    # Neither a later sync nor a stale choice should resolve a pending change.
    pending = exchange(client, [{**local_service, "base_modified_at": None}])
    assert len(pending["conflicts"]) == 1
    newer = exchange(client, [edit(both["services"][0], "web4", 7)])
    local_service.update(choice="local", base_modified_at=both["services"][0]["last_modified_at"])
    stale = exchange(client, [local_service])
    assert len(stale["conflicts"]) == 1
    assert stale["services"][0]["notes"] == "web4"
    local_service["base_modified_at"] = newer["services"][0]["last_modified_at"]
    resolved = exchange(client, [local_service])
    assert not resolved["conflicts"]
    assert resolved["services"][0]["notes"] == "phone2"
    assert resolved["payments"][0]["notes"] == "web3"
    local_payment.update(choice="remote", base_modified_at=both["payments"][0]["last_modified_at"])
    assert exchange(client, payments=[local_payment])["payments"][0]["notes"] == "web3"


def test_exchange_scopes_writes_and_suggestions_to_current_account(client, session):
    service, payment = initial(client)
    other = User(id=uuid4(), email="other@example.com", name="Other")
    session.add(other)
    session.add(UserEntitlement(user_id=other.id, plan="premium", status="active"))
    session.commit()
    request = SyncExchangeRequest(device_id="other", services=[edit(service, "other", 2)])
    with pytest.raises(HTTPException) as error:
        sync_exchange(request, session=session, user=other)
    assert error.value.status_code == 409
    session.rollback()
    extra = {**payment, "id": "new", "object_name_snapshot": "Oficina", "service_account_id": None}
    exchange(client, payments=[extra])
    assert client.get("/services/suggestions").json()["entities"] == ["casa", "Oficina"]
    assert exchange(client)["services"][0]["notes"] is None


def test_upgrade_from_device_timestamp_keeps_disjoint_changes_and_conflicts(client):
    service, payment = initial(client)
    exchange(client, [edit(service, "web", 3)])
    phone = edit(payment, "phone", 4)
    del phone["base_modified_at"]
    request = {
        "device_id": "phone",
        "last_sync_at": (BASE + timedelta(hours=1)).isoformat(),
        "services": [service],
        "payments": [phone],
    }
    result = client.post("/sync/exchange", json=request).json()
    assert not result["conflicts"]
    assert result["services"][0]["notes"] == "web"
    assert result["payments"][0]["notes"] == "phone"
    request["services"][0].update(notes="phone", last_modified_at=(BASE + timedelta(hours=5)).isoformat())
    result = client.post("/sync/exchange", json=request).json()
    assert len(result["conflicts"]) == 1
    assert result["services"][0]["notes"] == "web"


def test_exchange_needs_premium_and_deletion_needs_authenticated_session(session, monkeypatch):
    with pytest.raises(HTTPException) as error:
        sync_exchange(SyncExchangeRequest(device_id="phone"), session, session.get(User, USER_ID))
    assert error.value.status_code == 403
    app = create_app()
    app.dependency_overrides[get_session] = lambda: session
    monkeypatch.setattr(settings, "auth_provider", "supabase")
    with TestClient(app) as client:
        assert client.delete("/auth/me", headers={"X-User-Id": str(USER_ID)}).status_code == 401
    assert session.get(User, USER_ID) is not None


def test_account_deletion_is_authenticated_and_rolls_back_on_provider_error(client, session, monkeypatch):
    service, payment = initial(client)
    service_id = UUID(service["id"])
    session.add(ServiceException(service_account_id=service_id, start_date=date.today(), end_date=date.today()))
    session.add(ServiceVersion(service_account_id=service_id, version_number=1, snapshot_json={}, effective_from=date.today()))
    session.add(Attachment(user_id=USER_ID, payment_instance_id=UUID(payment["id"]), file_name="test",
                           file_url="test", mime_type="text/plain", size_bytes=2))
    other_id = uuid4()
    session.add(User(id=other_id, email="other@example.com", name="Other"))
    session.commit()
    monkeypatch.setattr(settings, "auth_provider", "local")
    assert client.delete("/auth/me").status_code == 403
    monkeypatch.setattr(settings, "auth_provider", "supabase")
    monkeypatch.setattr(settings, "supabase_url", "https://test.invalid")
    monkeypatch.setattr(settings, "supabase_service_role_key", "test-only")
    status_code = 503

    def fake_delete(url, headers, timeout):
        assert url == f"https://test.invalid/auth/v1/admin/users/{USER_ID}"
        assert headers["apikey"] == "test-only"
        return httpx.Response(status_code, request=httpx.Request("DELETE", url))

    monkeypatch.setattr(httpx, "delete", fake_delete)
    models = (ServiceException, ServiceVersion, Attachment, PaymentInstance, ServiceAccount,
              SyncDevice, SyncExternalId, UserEntitlement)
    assert client.delete("/auth/me").status_code == 503
    assert all(session.exec(select(model)).first() is not None for model in models)
    status_code = 200
    assert client.delete("/auth/me", headers={"X-User-Id": str(other_id)}).status_code == 204
    assert session.get(User, USER_ID) is None
    assert session.get(User, other_id) is not None
    assert all(session.exec(select(model)).first() is None for model in models)
