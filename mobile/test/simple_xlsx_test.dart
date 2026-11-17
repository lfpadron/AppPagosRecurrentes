import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';

import 'package:pagos_recurrentes_mobile/shared/export/simple_xlsx.dart';

void main() {
  test(
    'xlsx preserves numeric amounts, text identifiers and multiline cells',
    () {
      final bytes = buildSimpleXlsx(
        sheetName: 'Pagos',
        numericCells: true,
        rows: [
          ['numero_servicio', 'monto', 'notas'],
          ['001234567890123456789', 120.59, 'Primera línea\nSegunda\t"<&>"'],
          ['00002', 0, '=1+1'],
          ['00003', null, null],
        ],
      );
      final rows = SpreadsheetDecoder.decodeBytes(bytes).tables['Pagos']!.rows;
      expect(rows, hasLength(4));
      expect(rows[1], [
        '001234567890123456789',
        120.59,
        'Primera línea\nSegunda\t"<&>"',
      ]);
      expect(rows[2], ['00002', 0, '=1+1']);
      expect(rows[3][1], anyOf(null, ''));

      final archive = ZipDecoder().decodeBytes(bytes);
      final xml = utf8.decode(
        archive.findFile('xl/worksheets/sheet1.xml')!.content as List<int>,
      );
      expect(
        xml,
        contains('</sheetData><autoFilter ref="A1:C4"/></worksheet>'),
      );
    },
  );

  test('xlsx keeps existing text-only exports unchanged by default', () {
    final bytes = buildSimpleXlsx(
      sheetName: 'Servicios',
      rows: [
        ['monto'],
        [120.59],
      ],
    );
    final rows = SpreadsheetDecoder.decodeBytes(
      bytes,
    ).tables['Servicios']!.rows;
    expect(rows[1][0], '120.59');
  });
}
