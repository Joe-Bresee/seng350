#!/usr/bin/env python3
import argparse
import csv
import math
import statistics
import sys
from pathlib import Path


RAW_FIELDS = {
    "bus_id",
    "sequence",
    "message_id",
    "tag",
    "latency_ms",
    "jitter_ms",
    "archive_success",
    "notification_expected",
    "notification_delivered",
    "notification_queued",
    "notification_success",
    "throughput_msg_per_sec",
    "archive_success_rate",
}

SUMMARY_FIELDS = [
    "bus_count",
    "run",
    "dispatched",
    "archived",
    "archive_success_rate",
    "notifications_expected",
    "notifications_delivered",
    "notification_success_rate",
    "targeted_notification_message_success_rate",
    "general_interest_expected",
    "general_interest_delivered",
    "general_interest_delivery_rate",
    "duration_seconds",
    "throughput_msg_per_sec",
    "mean_ack_latency_ms",
    "p95_ack_latency_ms",
    "latency_stddev_ms",
    "mean_jitter_ms",
    "p95_jitter_ms",
    "critical_count",
    "critical_mean_ack_latency_ms",
    "critical_p95_ack_latency_ms",
    "critical_latency_stddev_ms",
    "risk_count",
    "risk_mean_ack_latency_ms",
    "risk_p95_ack_latency_ms",
    "risk_latency_stddev_ms",
    "normal_count",
]

COMBINED_RAW_FIELDS = [
    "bus_count",
    "run",
    "bus_id",
    "sequence",
    "message_id",
    "tag",
    "latency_ms",
    "jitter_ms",
    "success",
    "archive_success",
    "notification_expected",
    "notification_delivered",
    "notification_queued",
    "notification_success",
    "throughput_msg_per_sec",
    "success_rate",
    "archive_success_rate",
]


def percentile95(values):
    ordered = sorted(values)
    if not ordered:
        return 0.0
    return ordered[math.ceil(0.95 * len(ordered)) - 1]


def rate(successes, expected):
    return successes / expected if expected else 1.0


def ensure_csv_header(path, fields):
    if not path.exists() or path.stat().st_size == 0:
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("w", newline="", encoding="utf-8") as output_file:
            csv.writer(output_file).writerow(fields)


def read_samples(paths, expected_per_client):
    samples = []
    seen_messages = set()
    seen_buses = set()
    for path in paths:
        with path.open(newline="", encoding="utf-8") as raw_file:
            reader = csv.DictReader(raw_file)
            if not reader.fieldnames or not RAW_FIELDS.issubset(reader.fieldnames):
                raise ValueError(f"{path} does not have the required raw metrics columns")
            client_samples = list(reader)
        if len(client_samples) != expected_per_client:
            raise ValueError(
                f"{path} has {len(client_samples)} samples; expected {expected_per_client}"
            )
        for sample in client_samples:
            message_id = sample["message_id"]
            if message_id in seen_messages:
                raise ValueError(f"duplicate message ID in raw files: {message_id}")
            seen_messages.add(message_id)
            seen_buses.add(sample["bus_id"])
            sample["latency_ms"] = float(sample["latency_ms"])
            sample["jitter_ms"] = float(sample["jitter_ms"])
            sample["archive_success"] = int(sample["archive_success"])
            sample["notification_expected"] = int(sample["notification_expected"])
            sample["notification_delivered"] = int(sample["notification_delivered"])
            sample["notification_queued"] = int(sample["notification_queued"])
            sample["notification_success"] = int(sample["notification_success"])
            if (sample["archive_success"] not in (0, 1)
                    or sample["notification_success"] not in (0, 1)):
                raise ValueError(f"invalid success flag for {message_id}")
            if (sample["notification_expected"] < 0
                    or sample["notification_delivered"] < 0
                    or sample["notification_delivered"] > sample["notification_expected"]
                    or sample["notification_queued"] < 0
                    or sample["notification_queued"] > sample["notification_expected"]):
                raise ValueError(f"invalid notification counts for {message_id}")
            if not math.isfinite(sample["latency_ms"]) or sample["latency_ms"] < 0:
                raise ValueError(f"invalid acknowledgement latency for {message_id}")
            if not math.isfinite(sample["jitter_ms"]) or sample["jitter_ms"] < 0:
                raise ValueError(f"invalid latency jitter for {message_id}")
            samples.append(sample)

    return samples, seen_buses


def read_notification_summaries(paths, expected_buses):
    received = {
        "general_interest": 0,
        "critical_actions": 0,
        "risk_notifications": 0,
    }
    seen_buses = set()
    for path in paths:
        with path.open(newline="", encoding="utf-8") as summary_file:
            reader = csv.DictReader(summary_file)
            required_fields = {
                "bus_id",
                "general_interest_received",
                "critical_actions_received",
                "risk_notifications_received",
            }
            if not reader.fieldnames or not required_fields.issubset(reader.fieldnames):
                raise ValueError(f"{path} does not have the required notification summary columns")
            rows = list(reader)
        if len(rows) != 1:
            raise ValueError(f"{path} must contain exactly one notification summary row")
        row = rows[0]
        bus_id = row["bus_id"]
        if not bus_id or bus_id in seen_buses:
            raise ValueError(f"duplicate or empty bus ID in notification summaries: {bus_id}")
        seen_buses.add(bus_id)
        try:
            general_interest = int(row["general_interest_received"])
            critical_actions = int(row["critical_actions_received"])
            risk_notifications = int(row["risk_notifications_received"])
        except (KeyError, ValueError) as exception:
            raise ValueError(f"invalid notification counters in {path}") from exception
        if min(general_interest, critical_actions, risk_notifications) < 0:
            raise ValueError(f"negative notification count in {path}")
        received["general_interest"] += general_interest
        received["critical_actions"] += critical_actions
        received["risk_notifications"] += risk_notifications

    if seen_buses != expected_buses:
        missing = sorted(expected_buses - seen_buses)
        unexpected = sorted(seen_buses - expected_buses)
        raise ValueError(f"notification summary bus mismatch; missing={missing}, unexpected={unexpected}")
    return received


def main():
    parser = argparse.ArgumentParser(description="Aggregate raw Ice broker benchmark metrics.")
    parser.add_argument("--bus-count", required=True, type=int)
    parser.add_argument("--run", required=True, help="Run ID or run number")
    parser.add_argument("--image-count", required=True, type=int)
    parser.add_argument("--duration-seconds", required=True, type=float)
    parser.add_argument("--raw-output", required=True, type=Path)
    parser.add_argument("--summary-output", required=True, type=Path)
    parser.add_argument("--notification-summary", required=True, action="append", type=Path)
    parser.add_argument("raw_files", nargs="+", type=Path)
    arguments = parser.parse_args()

    if arguments.bus_count < 1 or arguments.image_count < 1:
        parser.error("bus-count and image-count must be positive")
    if not math.isfinite(arguments.duration_seconds) or arguments.duration_seconds <= 0:
        parser.error("duration-seconds must be a positive finite number")
    if len(arguments.raw_files) != arguments.bus_count:
        parser.error("the number of raw files must match bus-count")

    try:
        samples, buses = read_samples(arguments.raw_files, arguments.image_count)
        if len(buses) != arguments.bus_count:
            raise ValueError(f"found {len(buses)} distinct buses; expected {arguments.bus_count}")
        callback_receipts = read_notification_summaries(
            arguments.notification_summary, buses
        )
        latencies = [sample["latency_ms"] for sample in samples]
        jitters = [sample["jitter_ms"] for sample in samples]
        critical_latencies = [
            sample["latency_ms"] for sample in samples if sample["tag"] == "CRITICAL"
        ]
        risk_latencies = [
            sample["latency_ms"] for sample in samples if sample["tag"] == "RISK"
        ]
        normal_count = sum(sample["tag"] == "NORMAL" for sample in samples)
        archived = sum(sample["archive_success"] for sample in samples)
        notifications_expected = sum(sample["notification_expected"] for sample in samples)
        general_interest = [
            sample for sample in samples if sample["tag"] == "GENERALINTEREST"
        ]
        gi_expected = sum(sample["notification_expected"] for sample in general_interest)
        gi_delivered = callback_receipts["general_interest"]
        targeted_notifications_delivered = (
            callback_receipts["critical_actions"] + callback_receipts["risk_notifications"]
        )
        targeted_notifications_expected = sum(
            sample["notification_expected"]
            for sample in samples if sample["tag"] in ("CRITICAL", "RISK")
        )
        notifications_delivered = gi_delivered + targeted_notifications_delivered
        targeted_notifications = [
            sample for sample in samples if sample["tag"] in ("CRITICAL", "RISK")
        ]

        summary = {
            "bus_count": arguments.bus_count,
            "run": arguments.run,
            "dispatched": len(samples),
            "archived": archived,
            "archive_success_rate": rate(archived, len(samples)),
            "notifications_expected": notifications_expected,
            "notifications_delivered": notifications_delivered,
            "notification_success_rate": rate(notifications_delivered, notifications_expected),
            "targeted_notification_message_success_rate": rate(
                targeted_notifications_delivered, targeted_notifications_expected,
            ),
            "general_interest_expected": gi_expected,
            "general_interest_delivered": gi_delivered,
            "general_interest_delivery_rate": rate(gi_delivered, gi_expected),
            "duration_seconds": arguments.duration_seconds,
            "throughput_msg_per_sec": archived / arguments.duration_seconds,
            "mean_ack_latency_ms": statistics.mean(latencies) if latencies else 0.0,
            "p95_ack_latency_ms": percentile95(latencies),
            "latency_stddev_ms": statistics.pstdev(latencies) if latencies else 0.0,
            "mean_jitter_ms": statistics.mean(jitters) if jitters else 0.0,
            "p95_jitter_ms": percentile95(jitters),
            "critical_count": len(critical_latencies),
            "critical_mean_ack_latency_ms": (
                statistics.mean(critical_latencies) if critical_latencies else 0.0
            ),
            "critical_p95_ack_latency_ms": percentile95(critical_latencies),
            "critical_latency_stddev_ms": (
                statistics.pstdev(critical_latencies) if critical_latencies else 0.0
            ),
            "risk_count": len(risk_latencies),
            "risk_mean_ack_latency_ms": (
                statistics.mean(risk_latencies) if risk_latencies else 0.0
            ),
            "risk_p95_ack_latency_ms": percentile95(risk_latencies),
            "risk_latency_stddev_ms": (
                statistics.pstdev(risk_latencies) if risk_latencies else 0.0
            ),
            "normal_count": normal_count,
        }
        ensure_csv_header(arguments.raw_output, COMBINED_RAW_FIELDS)
        ensure_csv_header(arguments.summary_output, SUMMARY_FIELDS)
        with arguments.raw_output.open("a", newline="", encoding="utf-8") as output_file:
            writer = csv.DictWriter(output_file, fieldnames=COMBINED_RAW_FIELDS)
            for sample in samples:
                row = {
                    "bus_count": arguments.bus_count,
                    "run": arguments.run,
                    **sample,
                    "success": sample["archive_success"],
                    "success_rate": sample["archive_success_rate"],
                }
                writer.writerow(row)
        with arguments.summary_output.open("a", newline="", encoding="utf-8") as output_file:
            writer = csv.DictWriter(output_file, fieldnames=SUMMARY_FIELDS)
            writer.writerow(summary)
    except (OSError, ValueError, csv.Error) as exception:
        print(f"Unable to aggregate benchmark: {exception}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
