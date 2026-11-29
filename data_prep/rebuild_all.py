"""Refetch source data and rebuild the local 61-variable, 2023-2025 CSV."""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def run(*args):
    print("Running:", " ".join(str(x) for x in args), flush=True)
    subprocess.run(args, cwd=ROOT, check=True)


if __name__ == "__main__":
    run(sys.executable, ROOT / "previous_work" / "src" / "main.py", "--workspace", ROOT / "data" / "full-rebuild")
    run(sys.executable, ROOT / "data_prep" / "build_61.py")
