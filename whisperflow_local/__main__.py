"""Launch the live checkout with its macOS application identity."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def run():
    if not getattr(sys, "frozen", False) and "--studio-host" not in sys.argv:
        # Set the executable identity before AppKit registers with LaunchServices.
        # Keep the existing launcher's PID tree and Python environment.
        root = Path(__file__).resolve().parents[1]
        subprocess.run([str(root / "scripts/build_ui.sh")], cwd=root, check=True)
        os.execv(root / "build/WhisperFlow", [
            sys.executable, "-m", "whisperflow_local", "--studio-host", *sys.argv[1:],
        ])
    if "--selftest" in sys.argv:
        # paths.py resolves HOME at import time, before config or history opens.
        with tempfile.TemporaryDirectory(prefix="whisperflow-selftest-") as home:
            os.environ["HOME"] = home
            from .app import WhisperFlowApp
            WhisperFlowApp(testing=True)
            print("selftest OK: SwiftUI studio, preferences, history and native bridge")
        return
    from .app import main
    main()


if __name__ == "__main__":
    run()
