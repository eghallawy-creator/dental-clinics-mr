#!/usr/bin/env python3
"""Build the PowerSync Service config with the clinical Sync Streams inlined."""

from __future__ import annotations

import base64
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
service_path = ROOT / "infra" / "powersync-clinical" / "powersync.yaml.example"
streams_path = ROOT / "infra" / "powersync-clinical" / "sync-config.yaml.example"

service = service_path.read_text(encoding="utf-8")
streams = streams_path.read_text(encoding="utf-8").rstrip("\n")
needle = "sync_config:\n  path: sync-config.yaml"
if needle not in service:
    raise SystemExit("PowerSync service config no longer has the expected sync_config.path anchor.")

indented_streams = "\n".join("    " + line for line in streams.splitlines())
inline = "sync_config:\n  content: |\n" + indented_streams
rendered = service.replace(needle, inline, 1)
print(base64.b64encode(rendered.encode("utf-8")).decode("ascii"))
