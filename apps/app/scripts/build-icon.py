#!/usr/bin/env python3
"""Keep the original command as an entry point for the shared icon exporter."""
import os
from pathlib import Path

if __name__ == "__main__":
    script = Path(__file__).resolve().parents[3] / "scripts" / "export-icons.mjs"
    os.execvp("node", ["node", str(script)])
