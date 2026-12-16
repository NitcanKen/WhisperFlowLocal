# Private inference deployment

The recommended setup keeps SenseVoiceSmall on the Mac and runs the language
model separately. A co-hosting trial left too little GPU memory for reliable
operation. The speech service started, but the trial did not establish
transcription performance. Provision remote ASR separately if needed.

## Optional SSH forwarding

Start with a working SSH alias and a private vLLM service on the remote
loopback interface. For a service listening on port 8004, try a foreground
tunnel first. Replace the example alias with your own.

~~~sh
ssh -NT -o ExitOnForwardFailure=yes -L 127.0.0.1:18804:127.0.0.1:8004 my-model-host
~~~

In Settings → Models, use the base URL `http://127.0.0.1:18804/v1`, enter
the server's API key and choose **Find models**. Test a short, non-sensitive
dictation before using private material.

For automatic reconnection, stop the foreground tunnel first. If you already
have a tunnel on this port, keep it and skip installation. The following
command installs a per-user LaunchAgent and requires noninteractive SSH access.

~~~sh
.venv/bin/python scripts/install_tunnel.py my-model-host
~~~

To remove the agent installed by this script, run the following commands.

~~~sh
launchctl bootout "gui/$(id -u)/com.whisperflow.model-tunnel"
rm "$HOME/Library/LaunchAgents/com.whisperflow.model-tunnel.plist"
~~~

The tunnel only forwards traffic. It does not install a model or change
server settings. The client disables Qwen thinking and sets a task-specific
output budget up to a default ceiling of 4,096 tokens. The advanced editor can omit the reasoning-effort parameter for
servers that reject it.
