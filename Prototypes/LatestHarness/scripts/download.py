#!/usr/bin/env python3
"""Compatibility entry point for the shared verified runtime installer."""
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[3]
subprocess.run([sys.executable, str(root / "Scripts/harness-update.py"), "install"], check=True)
