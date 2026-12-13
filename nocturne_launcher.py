from __future__ import annotations

import sys
from pathlib import Path

# PyInstaller executes this file as __main__. Add the source root so the
# application is imported as a package and its relative imports work.
SOURCE_ROOT = Path(__file__).resolve().parent / "src"
sys.path.insert(0, str(SOURCE_ROOT))

from background_remover.app import main


if __name__ == "__main__":
    raise SystemExit(main())
