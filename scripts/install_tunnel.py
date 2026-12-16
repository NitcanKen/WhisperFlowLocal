"""Install the login-time SSH tunnel used by the private LLM."""
import argparse
import os
import re
from pathlib import Path
import plistlib
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("alias", help="Configured SSH host alias")
    alias = parser.parse_args().alias
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]*", alias):
        parser.error("Expected a host alias without SSH options")
    label = "com.whisperflow.model-tunnel"
    domain = f"gui/{os.getuid()}"
    home = Path.home()
    logs = home / "Library/Logs/WhisperFlow-Local"
    logs.mkdir(parents=True, exist_ok=True)
    path = home / "Library/LaunchAgents" / f"{label}.plist"
    path.parent.mkdir(parents=True, exist_ok=True)
    definition = {
        "Label": label,
        "ProgramArguments": [
            "/usr/bin/ssh", "-NT", "-o", "BatchMode=yes",
            "-o", "ExitOnForwardFailure=yes",
            "-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=3",
            "-L", "127.0.0.1:18804:127.0.0.1:8004",
            alias,
        ],
        "RunAtLoad": True, "KeepAlive": True, "ThrottleInterval": 10,
        "StandardOutPath": str(logs / "model-tunnel.log"),
        "StandardErrorPath": str(logs / "model-tunnel.log"),
    }
    path.write_bytes(plistlib.dumps(definition))
    path.chmod(0o600)
    subprocess.run(["launchctl", "bootout", f"{domain}/{label}"],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["launchctl", "bootstrap", domain, str(path)], check=True)
    print(f"Installed {path}; requires working SSH alias {alias}.")


if __name__ == "__main__":
    main()
