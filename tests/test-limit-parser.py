#!/usr/bin/env python3
"""Compatibility entry point for the structured reset/rotation regressions.

The former UTC-only example parser is no longer a recommended implementation.
These offline tests use captured event shapes; they never exhaust an account.
"""
from pathlib import Path
import runpy

runpy.run_path(str(Path(__file__).with_name('test-rotation-reference.py')), run_name='__main__')
