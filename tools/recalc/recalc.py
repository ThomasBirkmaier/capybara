#!/usr/bin/env python3
"""Entry point, so the tool runs from anywhere: python3 tools/recalc/recalc.py --export …"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from capyrecalc.__main__ import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main())
