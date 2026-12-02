from __future__ import annotations

import argparse
import csv
from datetime import date
from functools import lru_cache
import hashlib
from itertools import groupby
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
SENTINEL = "9999-01-01"
HEADERS = {
    "departments": ["dept_no", "dept_name"],
    "employees": ["emp_no", "birth_date", "first_name", "last_name", "gender", "hire_date"],
    "dept_emp": ["emp_no", "dept_no", "from_date", "to_date"],
    "dept_manager": ["emp_no", "dept_no", "from_date", "to_date"],
    "titles": ["emp_no", "title", "from_date", "to_date"],
    "salaries": ["emp_no", "salary", "from_date", "to_date"],
}
FILES = {t: [f"load_{t}.dump"] for t in HEADERS}
FILES["salaries"] = [f"load_salaries{i}.dump" for i in range(1, 4)]
INSERT = re.compile(r"^INSERT INTO `?(\w+)`? VALUES\s*(.*)$")
TUPLE = re.compile(r"^\((.*)\)[,;]?$", re.ASCII)
# Explicitly limited to literals used by these dumps, never executable expressions.
LITERAL_LIST = re.compile(r"(?:-?\d+|NULL|'(?:[^'\\]|\\.|'')*')(?:,(?:-?\d+|NULL|'(?:[^'\\]|\\.|'')*'))*")


def sha256(path: Path) -> str:
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


@lru_cache(maxsize=32768)
def checked_date(value: str) -> str:
    if date.fromisoformat(value).isoformat() != value:
        raise ValueError(f"Noncanonical date: {value!r}")
    return value


def read_dump(path: Path, table: str):
    """Yield (values, filename, line); reject unsupported SQL rather than executing it."""
    with path.open(encoding="utf-8-sig") as handle:
        for line_no, text in enumerate(handle, 1):
            text = text.strip()
            if not text or text.startswith("--"):
                continue
            insert = INSERT.fullmatch(text)
            if insert:
                if insert[1] != table:
                    raise ValueError(f"Wrong table in {path}:{line_no}")
                text = insert[2]
                if not text:
                    continue
            match = TUPLE.fullmatch(text)
            if not match or not LITERAL_LIST.fullmatch(match[1]):
                raise ValueError(f"Unsupported literal/SQL in {path}:{line_no}")
            values = next(csv.reader([match[1]], quotechar="'", escapechar="\\", strict=True))
            if len(values) != len(HEADERS[table]) or any(v == "NULL" for v in values):
                raise ValueError(f"Missing field/NULL in {path}:{line_no}")
            yield values, path.name, line_no


def process(source: Path, output: Path) -> dict:
    output.mkdir(parents=True, exist_ok=True)
    report = {
        "source_url": "https://github.com/datacharmer/test_db",
        "license": "CC BY-SA 3.0; see data/test_db/README.md",
        "interval_convention": "[from_date,to_date); blank to_date = unbounded upper",
        "sentinel_replaced": SENTINEL,
        "policy": "Full dataset. Quarantine empty intervals; deduplicate identical rows; fail on conflicts/overlaps. No coalescing or fabricated dates.",
        "source_files": {}, "tables": {}, "outputs": {},
    }
    try:
        report["source_commit"] = subprocess.check_output(
            ["git", "-C", str(source), "rev-parse", "HEAD"], stderr=subprocess.DEVNULL, text=True
        ).strip()
    except (FileNotFoundError, subprocess.CalledProcessError):
        report["source_commit"] = None
    employee_hire: dict[int, str] = {}
    departments: set[str] = set()
    manager_periods: dict[str, list] = {}
    with tempfile.TemporaryDirectory(prefix="employees_export_") as temporary:
        stage = Path(temporary)
        with (stage / "rejected_rows.csv").open("w", newline="", encoding="utf-8") as reject_file:
            rejected = csv.writer(reject_file, lineterminator="\n")
            rejected.writerow(["table_name", "source_file", "source_line", "reason", "original_row"])
            for table, headers in HEADERS.items():
                stats = dict(source_rows=0, output_rows=0, duplicates_removed=0,
                             empty_intervals_removed=0, open_intervals=0,
                             gaps=0, history_before_hire=0, adjacent_equal_values=0)
                report["tables"][table] = stats
                for filename in FILES[table]:
                    path = source / filename
                    report["source_files"][filename] = {"bytes": path.stat().st_size, "sha256": sha256(path)}

                def rows():
                    for filename in FILES[table]:
                        yield from read_dump(source / filename, table)

                output_names = ([f"salaries_{i}.csv" for i in range(1, 4)]
                                if table == "salaries" else [f"{table}.csv"])
                handles = [(stage / name).open("w", newline="", encoding="utf-8") for name in output_names]
                writers = [csv.writer(h, lineterminator="\n") for h in handles]
                for writer in writers:
                    writer.writerow(headers)
                try:
                    last_emp = -1
                    group_key = (lambda item: item[0][0]) if table == "departments" else (lambda item: int(item[0][0]))
                    for entity, group in groupby(rows(), key=group_key):
                        if table != "departments":
                            if entity <= last_emp:
                                raise ValueError(f"{table}: dump must be ordered by emp_no (got {entity})")
                            last_emp = entity
                        seen = set()
                        clean = []
                        for row, filename, line in group:
                            stats["source_rows"] += 1
                            original = tuple(row)
                            if original in seen:
                                stats["duplicates_removed"] += 1
                                rejected.writerow([table, filename, line, "identical_duplicate", json.dumps(row)])
                                continue
                            seen.add(original)
                            if table == "departments":
                                if not re.fullmatch(r"d\d{3}", row[0]) or not row[1].strip():
                                    raise ValueError(f"Invalid department {row}")
                                if row[0] in departments:
                                    raise ValueError(f"Conflicting department {row[0]}")
                                departments.add(row[0])
                            else:
                                if entity <= 0:
                                    raise ValueError(f"Invalid employee number {entity}")
                                if table == "employees":
                                    checked_date(row[1]); checked_date(row[5])
                                    if row[1] >= row[5] or row[4] not in ("M", "F"):
                                        raise ValueError(f"Invalid employee {row}")
                                    if entity in employee_hire:
                                        raise ValueError(f"Conflicting employee {entity}")
                                    employee_hire[entity] = row[5]
                                else:
                                    if entity not in employee_hire:
                                        raise ValueError(f"Orphan employee {entity}")
                                    if table in ("dept_emp", "dept_manager") and row[1] not in departments:
                                        raise ValueError(f"Orphan department {row[1]}")
                                    if table == "salaries" and int(row[1]) <= 0:
                                        raise ValueError(f"Nonpositive salary: {row}")
                                    start, end = map(checked_date, row[-2:])
                                    if start > end:
                                        raise ValueError(f"Reversed interval: {row}")
                                    if start == end:
                                        stats["empty_intervals_removed"] += 1
                                        rejected.writerow([table, filename, line, "empty_interval", json.dumps(row)])
                                        continue
                                    if start < employee_hire[entity]:
                                        stats["history_before_hire"] += 1
                                    if end == SENTINEL:
                                        row[-1] = ""
                                        stats["open_intervals"] += 1
                            clean.append((row, filename))
                        if table not in ("employees", "departments"):
                            clean.sort(key=lambda item: (item[0][-2], item[0][1]))
                            previous = None
                            for row, _ in clean:
                                if previous:
                                    end = previous[-1] or SENTINEL
                                    if row[-2] < end:
                                        raise ValueError(f"Overlapping {table} history: {previous}, {row}")
                                    if row[-2] > end:
                                        stats["gaps"] += 1
                                    elif previous[1] == row[1]:
                                        stats["adjacent_equal_values"] += 1
                                previous = row
                                if table == "dept_manager":
                                    manager_periods.setdefault(row[1], []).append(row)
                        for row, filename in clean:
                            index = FILES[table].index(filename) if table == "salaries" else 0
                            writers[index].writerow(row)
                            stats["output_rows"] += 1
                finally:
                    for handle in handles:
                        handle.close()
                for name in output_names:
                    with (stage / name).open(encoding="utf-8", newline="") as exported:
                        count = sum(1 for _ in csv.reader(exported)) - 1
                    report["outputs"][name] = {"rows": count, "sha256": sha256(stage / name)}
                print(f"{table}: {stats}", flush=True)
        for dept, periods in manager_periods.items():
            periods.sort(key=lambda row: row[-2])
            if any(b[-2] < (a[-1] or SENTINEL) for a, b in zip(periods, periods[1:])):
                raise ValueError(f"Overlapping managers in {dept}")
        report["outputs"]["rejected_rows.csv"] = {"sha256": sha256(stage / "rejected_rows.csv")}
        (stage / "quality_report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        for path in stage.iterdir():
            shutil.copyfile(path, output / path.name)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=ROOT / "data" / "test_db")
    parser.add_argument("--output", type=Path, default=ROOT / "data")
    args = parser.parse_args()
    process(args.source.resolve(), args.output.resolve())


if __name__ == "__main__":
    main()
