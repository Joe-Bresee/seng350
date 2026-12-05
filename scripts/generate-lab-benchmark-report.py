#!/usr/bin/env python3
import argparse
import csv
import html
import re
import statistics
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile


SCALE_FIELDS = [
    "bus_count",
    "runs",
    "mean_throughput_msg_per_sec",
    "mean_critical_p95_ack_latency_ms",
    "mean_latency_stddev_ms",
    "mean_archive_success_rate",
    "mean_general_interest_delivery_rate",
]


def read_csv(path):
    with path.open(newline="", encoding="utf-8") as file:
        rows = list(csv.DictReader(file))
    if not rows:
        raise ValueError(f"{path} contains no data rows")
    return rows


def scale_means(rows):
    metrics = (
        "throughput_msg_per_sec",
        "critical_p95_ack_latency_ms",
        "latency_stddev_ms",
        "archive_success_rate",
        "general_interest_delivery_rate",
    )
    grouped = {}
    for row in rows:
        grouped.setdefault(int(row["bus_count"]), []).append(row)
    result = []
    for bus_count, samples in sorted(grouped.items()):
        summary = {"bus_count": bus_count, "runs": len(samples)}
        for field in metrics:
            summary[f"mean_{field}"] = statistics.mean(float(row[field]) for row in samples)
        result.append(summary)
    return result


def excel_column(index):
    result = ""
    while index:
        index, remainder = divmod(index - 1, 26)
        result = chr(65 + remainder) + result
    return result


def excel_value(value):
    if isinstance(value, (int, float)):
        return value
    if re.fullmatch(r"[+-]?\d+", value):
        return int(value)
    if re.fullmatch(r"[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?", value):
        return float(value)
    return value


def worksheet_xml(headers, rows, drawing=False):
    xml_rows = []
    for row_number, values in enumerate([headers, *rows], 1):
        cells = []
        for column_number, value in enumerate(values, 1):
            reference = f"{excel_column(column_number)}{row_number}"
            value = excel_value(value)
            if isinstance(value, (int, float)):
                cells.append(f'<c r="{reference}"><v>{value}</v></c>')
            else:
                escaped = html.escape(str(value), quote=False)
                cells.append(
                    f'<c r="{reference}" t="inlineStr"><is><t>{escaped}</t></is></c>'
                )
        xml_rows.append(f'<row r="{row_number}">{"".join(cells)}</row>')
    drawing_tag = '<drawing r:id="rId1"/>' if drawing else ""
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        f'<sheetData>{"".join(xml_rows)}</sheetData>{drawing_tag}</worksheet>'
    )


def chart_xml(title, series, row_count, percent=False):
    category_range = f"'Scale Means'!$A$2:$A${row_count + 1}"
    series_xml = []
    for index, (header_index, _) in enumerate(series):
        column = excel_column(header_index)
        series_xml.append(
            '<c:ser>'
            f'<c:idx val="{index}"/><c:order val="{index}"/>'
            f'<c:tx><c:strRef><c:f>\'Scale Means\'!${column}$1</c:f></c:strRef></c:tx>'
            '<c:marker><c:symbol val="circle"/><c:size val="6"/></c:marker>'
            f'<c:cat><c:numRef><c:f>{category_range}</c:f></c:numRef></c:cat>'
            f'<c:val><c:numRef><c:f>\'Scale Means\'!${column}$2:${column}${row_count + 1}</c:f></c:numRef></c:val>'
            '<c:smooth val="0"/></c:ser>'
        )
    value_axis_id = 100 + len(series)
    title_xml = html.escape(title)
    value_axis_max = '<c:max val="1"/>' if percent else ""
    number_format = "0%" if percent else "0.00"
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<c:lang val="en-US"/><c:chart>'
        '<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr/></a:pPr>'
        f'<a:r><a:rPr lang="en-US"/><a:t>{title_xml}</a:t></a:r>'
        '</a:p></c:rich></c:tx><c:overlay val="0"/></c:title>'
        '<c:plotArea><c:layout/><c:lineChart><c:grouping val="standard"/>'
        '<c:varyColors val="0"/>'
        + "".join(series_xml)
        + f'<c:axId val="10"/><c:axId val="{value_axis_id}"/></c:lineChart>'
        '<c:catAx><c:axId val="10"/><c:scaling><c:orientation val="minMax"/></c:scaling>'
        '<c:axPos val="b"/><c:tickLblPos val="nextTo"/><c:crossAx '
        f'val="{value_axis_id}"/><c:crosses val="autoZero"/></c:catAx>'
        f'<c:valAx><c:axId val="{value_axis_id}"/><c:scaling><c:orientation val="minMax"/>'
        f'{value_axis_max}</c:scaling><c:axPos val="l"/><c:majorGridlines/>'
        f'<c:numFmt formatCode="{number_format}" sourceLinked="0"/>'
        '<c:crossAx val="10"/><c:crosses val="autoZero"/>'
        '<c:crossBetween val="between"/></c:valAx></c:plotArea>'
        '<c:legend><c:legendPos val="b"/><c:layout/></c:legend>'
        '<c:plotVisOnly val="1"/><c:dispBlanksAs val="gap"/></c:chart></c:chartSpace>'
    )


def drawing_xml():
    anchors = []
    positions = ((0, 7, 8, 22), (8, 7, 16, 22), (0, 23, 8, 38), (8, 23, 16, 38))
    for index, (from_col, from_row, to_col, to_row) in enumerate(positions, 1):
        anchors.append(
            '<xdr:twoCellAnchor><xdr:from>'
            f'<xdr:col>{from_col}</xdr:col><xdr:colOff>0</xdr:colOff>'
            f'<xdr:row>{from_row}</xdr:row><xdr:rowOff>0</xdr:rowOff>'
            '</xdr:from><xdr:to>'
            f'<xdr:col>{to_col}</xdr:col><xdr:colOff>0</xdr:colOff>'
            f'<xdr:row>{to_row}</xdr:row><xdr:rowOff>0</xdr:rowOff>'
            '</xdr:to><xdr:graphicFrame macro="">'
            f'<xdr:nvGraphicFramePr><xdr:cNvPr id="{index}" name="Chart {index}"/>'
            '<xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr>'
            '<xdr:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></xdr:xfrm>'
            '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart">'
            f'<c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" r:id="rId{index}"/>'
            '</a:graphicData></a:graphic></xdr:graphicFrame><xdr:clientData/></xdr:twoCellAnchor>'
        )
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        + "".join(anchors)
        + '</xdr:wsDr>'
    )


def write_workbook(path, raw_rows, summary_rows, scales, allocations):
    raw_headers = list(raw_rows[0])
    summary_headers = list(summary_rows[0])
    allocation_headers = list(allocations[0]) if allocations else []
    sheets = [
        ("Raw Messages", raw_headers, [[row[key] for key in raw_headers] for row in raw_rows]),
        ("Run Summary", summary_headers, [[row[key] for key in summary_headers] for row in summary_rows]),
        ("Scale Means", SCALE_FIELDS, [[row[field] for field in SCALE_FIELDS] for row in scales]),
    ]
    if allocation_headers:
        sheets.append((
            "Host Allocation",
            allocation_headers,
            [[row[key] for key in allocation_headers] for row in allocations],
        ))

    overrides = "".join(
        f'<Override PartName="/xl/worksheets/sheet{index}.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        for index in range(1, len(sheets) + 1)
    )
    sheet_tags = "".join(
        f'<sheet name="{html.escape(name)}" sheetId="{index}" r:id="rId{index}"/>'
        for index, (name, _, _) in enumerate(sheets, 1)
    )
    relation_tags = "".join(
        f'<Relationship Id="rId{index}" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" '
        f'Target="worksheets/sheet{index}.xml"/>'
        for index in range(1, len(sheets) + 1)
    )
    chart_types = "".join(
        f'<Override PartName="/xl/charts/chart{index}.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.drawingml.chart+xml"/>'
        for index in range(1, 5)
    )
    drawing_type = (
        '<Override PartName="/xl/drawings/drawing1.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>'
    )
    scale_columns = (
        (3, "Aggregate Throughput by Fleet Size"),
        (4, "Critical p95 Acknowledgement Latency by Fleet Size"),
        (5, "Latency Standard Deviation by Fleet Size"),
    )
    chart_specs = [
        (column, title, False)
        for column, title in scale_columns
    ] + [(6, "Archive and General-Interest Success Rates", True)]
    with ZipFile(path, "w", ZIP_DEFLATED) as archive:
        archive.writestr(
            "[Content_Types].xml",
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
            '<Default Extension="xml" ContentType="application/xml"/>'
            '<Override PartName="/xl/workbook.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
            f"{overrides}{drawing_type}{chart_types}</Types>",
        )
        archive.writestr(
            "_rels/.rels",
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" '
            'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" '
            'Target="xl/workbook.xml"/></Relationships>',
        )
        archive.writestr(
            "xl/workbook.xml",
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
            'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
            f"<sheets>{sheet_tags}</sheets></workbook>",
        )
        archive.writestr(
            "xl/_rels/workbook.xml.rels",
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            f"{relation_tags}</Relationships>",
        )
        for index, (_, headers, rows) in enumerate(sheets, 1):
            archive.writestr(
                f"xl/worksheets/sheet{index}.xml",
                worksheet_xml(headers, rows, drawing=index == 3),
            )
        archive.writestr(
            "xl/worksheets/_rels/sheet3.xml.rels",
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" '
            'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" '
            'Target="../drawings/drawing1.xml"/></Relationships>',
        )
        archive.writestr("xl/drawings/drawing1.xml", drawing_xml())
        drawing_relations = "".join(
            f'<Relationship Id="rId{index}" '
            'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart" '
            f'Target="../charts/chart{index}.xml"/>'
            for index in range(1, 5)
        )
        archive.writestr(
            "xl/drawings/_rels/drawing1.xml.rels",
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            f'{drawing_relations}</Relationships>',
        )
        for index, (column, title, percent) in enumerate(chart_specs, 1):
            series = [(column, SCALE_FIELDS[column - 1])]
            if index == 4:
                series.append((7, SCALE_FIELDS[6]))
            archive.writestr(
                f"xl/charts/chart{index}.xml",
                chart_xml(title, series, len(scales), percent),
            )


def svg_plot(path, title, y_label, scale_rows, series, percent=False):
    width, height = 960, 560
    left, top, right, bottom = 100, 75, 35, 100
    plot_width = width - left - right
    plot_height = height - top - bottom
    counts = [int(row["bus_count"]) for row in scale_rows]
    all_values = [float(row[field]) for _, field, _ in series for row in scale_rows]
    maximum = 100.0 if percent else max(all_values, default=1.0) * 1.15
    maximum = max(maximum, 1.0)
    colors = ["#2457A6", "#C43C35", "#27864B"]
    elements = [
        f'<text x="{width / 2}" y="35" text-anchor="middle" font-size="21" font-family="sans-serif">{html.escape(title)}</text>',
        f'<text x="25" y="{top + plot_height / 2}" transform="rotate(-90 25 {top + plot_height / 2})" text-anchor="middle" font-size="15" font-family="sans-serif">{html.escape(y_label)}</text>',
        f'<line x1="{left}" y1="{top}" x2="{left}" y2="{top + plot_height}" stroke="#333"/>',
        f'<line x1="{left}" y1="{top + plot_height}" x2="{left + plot_width}" y2="{top + plot_height}" stroke="#333"/>',
    ]
    for tick in range(6):
        value = maximum * tick / 5
        y = top + plot_height - plot_height * tick / 5
        label = f"{value:.0f}%" if percent else f"{value:.2f}"
        elements.append(
            f'<line x1="{left}" y1="{y:.1f}" x2="{left + plot_width}" y2="{y:.1f}" stroke="#ddd"/>'
            f'<text x="{left - 12}" y="{y + 5:.1f}" text-anchor="end" font-size="12" font-family="sans-serif">{label}</text>'
        )
    x_positions = [
        left + plot_width * (index / max(1, len(counts) - 1))
        for index in range(len(counts))
    ]
    for index, bus_count in enumerate(counts):
        elements.append(
            f'<text x="{x_positions[index]:.1f}" y="{top + plot_height + 25}" text-anchor="middle" font-size="13" font-family="sans-serif">{bus_count}</text>'
        )
    elements.append(
        f'<text x="{left + plot_width / 2}" y="{height - 28}" text-anchor="middle" font-size="15" font-family="sans-serif">Concurrent bus simulators</text>'
    )
    for series_index, (name, field, color_override) in enumerate(series):
        color = color_override or colors[series_index % len(colors)]
        points = []
        for index, row in enumerate(scale_rows):
            value = float(row[field])
            if percent:
                value *= 100
            x = x_positions[index]
            y = top + plot_height - plot_height * value / maximum
            points.append((x, y))
        point_string = " ".join(f"{x:.1f},{y:.1f}" for x, y in points)
        elements.append(
            f'<polyline points="{point_string}" fill="none" stroke="{color}" stroke-width="3"/>'
        )
        for index, (x, y) in enumerate(points):
            value = float(scale_rows[index][field])
            if percent:
                value *= 100
            label = f"{value:.1f}%" if percent else f"{value:.2f}"
            elements.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="5" fill="{color}"/>')
            elements.append(
                f'<text x="{x:.1f}" y="{y - 10:.1f}" text-anchor="middle" font-size="11" font-family="sans-serif">{label}</text>'
            )
        legend_y = height - 66 + series_index * 18
        elements.append(
            f'<line x1="{left + 20}" y1="{legend_y}" x2="{left + 45}" y2="{legend_y}" stroke="{color}" stroke-width="3"/>'
            f'<text x="{left + 52}" y="{legend_y + 5}" font-size="12" font-family="sans-serif">{html.escape(name)}</text>'
        )
    svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">'
        '<rect width="100%" height="100%" fill="white"/>'
        + "".join(elements)
        + "</svg>"
    )
    path.write_text(svg, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description="Generate report artifacts for a distributed Ice benchmark.")
    parser.add_argument("--raw", required=True, type=Path)
    parser.add_argument("--summary", required=True, type=Path)
    parser.add_argument("--allocation", required=True, type=Path)
    parser.add_argument("--out-dir", required=True, type=Path)
    arguments = parser.parse_args()

    arguments.out_dir.mkdir(parents=True, exist_ok=True)
    raw_rows = read_csv(arguments.raw)
    summary_rows = read_csv(arguments.summary)
    allocation_rows = read_csv(arguments.allocation)
    scales = scale_means(summary_rows)
    with (arguments.out_dir / "scale-summary.csv").open("w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=SCALE_FIELDS)
        writer.writeheader()
        writer.writerows(scales)

    plot_specs = [
        (
            "throughput.svg",
            "Aggregate Throughput by Fleet Size",
            "Archived messages per second",
            [("Throughput", "mean_throughput_msg_per_sec", "#2457A6")],
            False,
        ),
        (
            "critical-latency.svg",
            "Critical Alert Acknowledgement Latency by Fleet Size",
            "Critical p95 acknowledgement latency (ms)",
            [("Critical p95", "mean_critical_p95_ack_latency_ms", "#C43C35")],
            False,
        ),
        (
            "jitter.svg",
            "Latency Standard Deviation by Fleet Size",
            "Population standard deviation of acknowledgement latency (ms)",
            [("Latency standard deviation", "mean_latency_stddev_ms", "#7651A8")],
            False,
        ),
        (
            "success-rates.svg",
            "Archive and General-Interest Delivery Success by Fleet Size",
            "Success rate",
            [
                ("Archive success", "mean_archive_success_rate", "#27864B"),
                ("General-interest broadcast delivery", "mean_general_interest_delivery_rate", "#2457A6"),
            ],
            True,
        ),
    ]
    for filename, title, y_label, series, percent in plot_specs:
        svg_plot(arguments.out_dir / filename, title, y_label, scales, series, percent)

    write_workbook(
        arguments.out_dir / "distributed-benchmark.xlsx",
        raw_rows,
        summary_rows,
        scales,
        allocation_rows,
    )
    print(f"Generated report artifacts in {arguments.out_dir}")


if __name__ == "__main__":
    main()
