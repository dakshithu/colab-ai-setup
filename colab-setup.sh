#!/usr/bin/env bash
set -euo pipefail
# Run only on an authorized Linux GPU runtime that permits remote access.
# Usage: bash colab-setup.sh /path/to/windows-public-key.pub
[[ $(id -u) == 0 ]] || { echo "Run as root"; exit 1; }
KEY_FILE=${1:?Provide your SSH public key file}
ssh-keygen -l -f "$KEY_FILE" >/dev/null
MODEL=${MODEL:-qwen2.5-coder:3b}
apt-get update -qq
apt-get install -y -qq curl zstd openssh-server
command -v ollama >/dev/null || curl -fsSL https://ollama.com/install.sh | sh
command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh
if ! curl -fsS http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
  OLLAMA_HOST=127.0.0.1:11434 nohup ollama serve >/tmp/ollama.log 2>&1 </dev/null &
fi
export OLLAMA_HOST=127.0.0.1:11434
for i in $(seq 1 60); do
  if curl -fsS http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then break; fi
  sleep 1
done
curl -fsS http://127.0.0.1:11434/api/tags >/dev/null
ollama pull "$MODEL"
TS=(tailscale --socket=/tmp/tailscaled.sock)
if ! "${TS[@]}" status --json >/dev/null 2>&1; then
  if [[ ! -S /tmp/tailscaled.sock ]]; then
    nohup tailscaled --tun=userspace-networking --state=/tmp/tailscaled.state --socket=/tmp/tailscaled.sock >/tmp/tailscaled.log 2>&1 </dev/null &
  fi
fi
for i in $(seq 1 30); do
  [[ -S /tmp/tailscaled.sock ]] && break
  sleep 1
done
echo "Authorize this device using the Tailscale URL below."
"${TS[@]}" up --timeout=10m
install -d -m 700 /root/.ssh
touch /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
KEY=$(cat "$KEY_FILE")
grep -qxF "$KEY" /root/.ssh/authorized_keys || printf '%s\n' "$KEY" >> /root/.ssh/authorized_keys
mkdir -p /run/sshd
ssh-keygen -A
if ! ss -ltn | grep -q '127.0.0.1:2222 '; then
  /usr/sbin/sshd -p 2222 -o ListenAddress=127.0.0.1 -o PermitRootLogin=prohibit-password -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o PubkeyAuthentication=yes
fi
"${TS[@]}" serve --bg --tcp=2222 tcp://127.0.0.1:2222
IP=$("${TS[@]}" ip -4)
echo "Tailnet IP: $IP"
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
echo "Verify the SSH host fingerprint above before accepting it."
printf 'Windows SSH: ssh -i "$env:USERPROFILE\\.ssh\\colab_ed25519" -p 2222 root@%s\n' "$IP"
printf 'Windows API tunnel: ssh -N -L 11434:127.0.0.1:11434 -i "$env:USERPROFILE\\.ssh\\colab_ed25519" -p 2222 root@%s\n' "$IP"
echo "Ollama model: $MODEL"
