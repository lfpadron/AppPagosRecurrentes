from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException
from fastapi.encoders import jsonable_encoder
from sqlalchemy import func
from sqlmodel import Session, select

from app.api.deps import get_current_user, get_current_user_id
from app.db.session import get_session
from app.models.base import utc_now
from app.models.payment_instance import PaymentInstance
from app.models.service_account import ServiceAccount
from app.models.sync_device import SyncDevice
from app.models.user import User
from app.schemas.payments import PaymentInstanceRead
from app.schemas.services import ServiceAccountRead
from app.schemas.sync import (
    SyncBootstrapRequest,
    SyncBootstrapResponse,
    SyncDeviceStatus,
    SyncExchangeRequest,
    SyncExchangeResponse,
    SyncPullResponse,
    SyncStatusResponse,
)
from app.services.sync import _aware_utc, bootstrap_from_device
from app.services.users import is_user_premium

router = APIRouter(prefix="/sync", tags=["sync"])


@router.get("/status", response_model=SyncStatusResponse)
def sync_status(
    session: Session = Depends(get_session),
    user: User = Depends(get_current_user),
) -> SyncStatusResponse:
    devices = session.exec(
        select(SyncDevice)
        .where(SyncDevice.user_id == user.id)
        .order_by(SyncDevice.updated_at.desc())
    ).all()
    return SyncStatusResponse(
        user_id=user.id,
        is_premium=is_user_premium(session, user),
        server_time=utc_now(),
        service_count=_count(session, ServiceAccount, user.id),
        payment_count=_count(session, PaymentInstance, user.id),
        device_count=len(devices),
        devices=[
            SyncDeviceStatus(
                device_id=device.device_id,
                platform=device.platform,
                app_schema_version=device.app_schema_version,
                last_seen_at=device.last_seen_at,
                last_bootstrap_at=device.last_bootstrap_at,
                updated_at=device.updated_at,
            )
            for device in devices
        ],
    )


@router.post("/bootstrap", response_model=SyncBootstrapResponse)
def sync_bootstrap(
    payload: SyncBootstrapRequest,
    session: Session = Depends(get_session),
    user_id: UUID = Depends(get_current_user_id),
) -> SyncBootstrapResponse:
    return bootstrap_from_device(session, user_id=user_id, payload=payload)


@router.post("/exchange", response_model=SyncExchangeResponse)
def sync_exchange(
    payload: SyncExchangeRequest,
    session: Session = Depends(get_session),
    user: User = Depends(get_current_user),
) -> SyncExchangeResponse:
    if not is_user_premium(session, user):
        raise HTTPException(403, "La sincronización requiere un plan Premium activo.")
    result = bootstrap_from_device(session, user_id=user.id, payload=payload)
    snapshot = sync_pull(session=session, user_id=user.id)
    response = SyncExchangeResponse(
        **snapshot.model_dump(),
        service_id_map=result.service_id_map,
        payment_id_map=result.payment_id_map,
        conflicts=result.conflicts,
    )
    session.commit()
    return response


@router.get("/pull", response_model=SyncPullResponse)
def sync_pull(
    session: Session = Depends(get_session),
    user_id: UUID = Depends(get_current_user_id),
) -> SyncPullResponse:
    services = session.exec(
        select(ServiceAccount)
        .where(ServiceAccount.user_id == user_id)
        .order_by(ServiceAccount.object_name, ServiceAccount.service_name)
    ).all()
    payments = session.exec(
        select(PaymentInstance)
        .where(PaymentInstance.user_id == user_id)
        .order_by(PaymentInstance.due_date, PaymentInstance.created_at)
    ).all()
    def encode(item, schema):
        record = schema.model_validate(item)
        record.last_modified_at = _aware_utc(record.last_modified_at)
        return jsonable_encoder(record)

    return SyncPullResponse(
        services=[encode(item, ServiceAccountRead) for item in services],
        payments=[encode(item, PaymentInstanceRead) for item in payments],
    )


def _count(session: Session, model, user_id: UUID) -> int:
    statement = select(func.count()).select_from(model).where(model.user_id == user_id)
    return session.exec(statement).one()
