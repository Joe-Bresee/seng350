#!/usr/bin/env python3
"""Generate benchmark plots, summary CSV, and Excel workbook using pandas, matplotlib, and openpyxl."""

import argparse
from pathlib import Path

import matplotlib.pyplot as plt
import pandas as pd
from openpyxl.chart import LineChart, Reference

SCALE_METRICS = [
    "throughput_msg_per_sec",
    "critical_p95_ack_latency_ms",
    "latency_stddev_ms",
    "archive_success_rate",
    "general_interest_delivery_rate",
]

PLOT_SPECS = [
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


def compute_scale_means(summary_df: pd.DataFrame) -> pd.DataFrame:
    grouped = summary_df.groupby("bus_count", as_index=False)
    scale_df = grouped.agg(
        runs=("bus_count", "size"),
        **{f"mean_{col}": (col, "mean") for col in SCALE_METRICS},
    )
    return scale_df.sort_values("bus_count").reset_index(drop=True)


def render_plot(path: Path, title: str, y_label: str, scale_df: pd.DataFrame, series, percent: bool) -> None:
    fig, ax = plt.subplots(figsize=(9, 5.2))
    counts = scale_df["bus_count"].tolist()
    x_positions = list(range(len(counts)))

    for label, field, color in series:
        values = scale_df[field] * (100.0 if percent else 1.0)
        ax.plot(x_positions, values, marker="o", linewidth=2.5, label=label, color=color)
        for x, y in zip(x_positions, values):
            text = f"{y:.1f}%" if percent else f"{y:.2f}"
            ax.annotate(text, (x, y), textcoords="offset points", xytext=(0, 8), ha="center", fontsize=9)

    ax.set_title(title)
    ax.set_xlabel("Concurrent bus simulators")
    ax.set_ylabel(y_label)
    ax.set_xticks(x_positions)
    ax.set_xticklabels([str(c) for c in counts])
    if percent:
        ax.set_ylim(0, 105)
    ax.grid(True, linestyle="--", alpha=0.4)
    if len(series) > 1:
        ax.legend(loc="lower left")

    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)


def add_excel_chart(sheet, title: str, cols: list[int], row_count: int, anchor: str, percent: bool = False) -> None:
    chart = LineChart()
    chart.title = title
    chart.style = 2
    chart.y_axis.number_format = "0%" if percent else "0.00"
    if percent:
        chart.y_axis.scaling.max = 1.0

    cats = Reference(sheet, min_col=1, min_row=2, max_row=row_count + 1)
    for col in cols:
        data = Reference(sheet, min_col=col, min_row=1, max_row=row_count + 1)
        chart.add_data(data, titles_from_data=True)
    chart.set_categories(cats)
    sheet.add_chart(chart, anchor)


def write_workbook(
    path: Path,
    raw_df: pd.DataFrame,
    summary_df: pd.DataFrame,
    scale_df: pd.DataFrame,
    allocation_df: pd.DataFrame,
) -> None:
    with pd.ExcelWriter(path, engine="openpyxl") as writer:
        raw_df.to_excel(writer, sheet_name="Raw Messages", index=False)
        summary_df.to_excel(writer, sheet_name="Run Summary", index=False)
        scale_df.to_excel(writer, sheet_name="Scale Means", index=False)
        if not allocation_df.empty:
            allocation_df.to_excel(writer, sheet_name="Host Allocation", index=False)

        scale_sheet = writer.sheets["Scale Means"]
        n = len(scale_df)
        add_excel_chart(scale_sheet, "Aggregate Throughput by Fleet Size", [3], n, "A8")
        add_excel_chart(scale_sheet, "Critical p95 Acknowledgement Latency by Fleet Size", [4], n, "I8")
        add_excel_chart(scale_sheet, "Latency Standard Deviation by Fleet Size", [5], n, "A24")
        add_excel_chart(scale_sheet, "Archive and General-Interest Success Rates", [6, 7], n, "I24", percent=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate report artifacts for a distributed Ice benchmark.")
    parser.add_argument("--raw", required=True, type=Path)
    parser.add_argument("--summary", required=True, type=Path)
    parser.add_argument("--allocation", required=True, type=Path)
    parser.add_argument("--out-dir", required=True, type=Path)
    args = parser.parse_args()

    args.out_dir.mkdir(parents=True, exist_ok=True)
    raw_df = pd.read_csv(args.raw)
    summary_df = pd.read_csv(args.summary)
    allocation_df = pd.read_csv(args.allocation)

    scale_df = compute_scale_means(summary_df)
    scale_df.to_csv(args.out_dir / "scale-summary.csv", index=False)

    for filename, title, y_label, series, percent in PLOT_SPECS:
        render_plot(args.out_dir / filename, title, y_label, scale_df, series, percent)

    write_workbook(
        args.out_dir / "distributed-benchmark.xlsx",
        raw_df,
        summary_df,
        scale_df,
        allocation_df,
    )
    print(f"Generated report artifacts in {args.out_dir}")


if __name__ == "__main__":
    main()
