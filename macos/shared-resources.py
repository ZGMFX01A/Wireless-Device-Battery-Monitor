#!/usr/bin/env python3
"""Export the upstream Rust UI dictionary without copying the translations."""
import json
import re
import sys
from pathlib import Path


def export(source: Path, destination: Path) -> None:
    rust_string = r'"(?:[^"\\]|\\.)*"'
    dictionary = source.read_text(encoding="utf-8").split('let (z, e, r) = match key {', 1)[1]
    visible = re.compile(
        r'"([\w.]+)"\s*=>\s*(?:\{\s*)?\(\s*'
        + rf'({rust_string})\s*,\s*({rust_string})\s*,\s*({rust_string})\s*,?\s*\)'
    )
    triples = {key: [json.loads(value) for value in values]
               for key, *values in visible.findall(dictionary)}
    required = {"app.header_title", "tray.quit", "settings.title", "settings.tray_priority.bluetooth_first"}
    if not required.issubset(triples) or len(triples) < 120:
        raise ValueError("unexpected shape of upstream UI strings")
    destination.write_text(json.dumps(triples, ensure_ascii=False, sort_keys=True), encoding="utf-8")


if __name__ == "__main__":
    export(Path(sys.argv[1]), Path(sys.argv[2]))
