#!/usr/bin/env bash
set -euo pipefail
umask 077

health_url=${KIKOTO_MAINTENANCE_HEALTH_URL:-http://127.0.0.1:7655/health}
required_mount=${KIKOTO_MAINTENANCE_MOUNT:-}

log() {
    logger -t kikoto-maintenance -- "$*"
    printf '%s\n' "$*"
}

if ! container=$(timeout 8 docker compose ps --all --quiet kikoto); then
    log 'Kikoto Compose project is unavailable'
    exit 1
fi
if [[ ! "$container" =~ ^[0-9a-f]{12,64}$ ]]; then
    log 'A single Kikoto container is required for automatic recovery'
    exit 0
fi

format='{{.Id}} {{.State.Status}} {{.State.Pid}} {{index .Config.Labels "com.docker.compose.project"}} {{index .Config.Labels "com.docker.compose.service"}}'
if ! details=$(timeout 6 docker inspect --format "$format" "$container"); then
    exit 1
fi
read -r id status pid project service <<< "$details"
if [[ "$service" != kikoto || "$status" != running || ! "$pid" =~ ^[1-9][0-9]*$ ]]; then
    log "Kikoto state=$status; automatic restart skipped"
    exit 0
fi
if [[ ! "$project" =~ ^[a-z0-9][a-z0-9_-]*$ ]]; then
    log 'Cannot identify the Kikoto Compose project'
    exit 1
fi

state="${XDG_STATE_HOME:-$HOME/.local/state}/kikoto-maintenance/$project"
mkdir -p -- "$state"
exec 9> "$state/lock"
flock -n 9 || exit 0

cgroup=$(awk -F: '$1 == "0" {print $3}' "/proc/$pid/cgroup" 2>/dev/null) || exit 0
cgroup_root="/sys/fs/cgroup$cgroup"
if [[ "$cgroup" != /* || ! -r "$cgroup_root/memory.stat" ]] ||
    [[ "$cgroup" != */"$id" && "$cgroup" != */docker-"$id".scope ]]; then
    log "project=$project requires a local Docker host with cgroup v2 memory accounting"
    exit 1
fi
read -r anon file shmem < <(awk '
    $1 == "anon" {anon=$2}
    $1 == "file" {file=$2}
    $1 == "shmem" {shmem=$2}
    END {print anon+0, file+0, shmem+0}
' "$cgroup_root/memory.stat")
vm_available=$(awk '$1 == "MemAvailable:" {print $2}' /proc/meminfo)
now=$(date +%s)

previous_id= previous_pid=0 last_sample=0 failures=0 high=0 last_attempt=0
if [[ -r "$state/status" ]] &&
    read -r previous_id previous_pid last_sample failures high last_attempt < "$state/status"; then
    for number in "$previous_pid" "$last_sample" "$failures" "$high" "$last_attempt"; do
        if [[ ! "$number" =~ ^(0|[1-9][0-9]{0,11})$ ]]; then
            previous_id= previous_pid=0 last_sample=0 failures=0 high=0 last_attempt=0
            break
        fi
    done
else
    previous_id= previous_pid=0 last_sample=0 failures=0 high=0 last_attempt=0
fi
if [[ "$id" != "$previous_id" || "$pid" != "$previous_pid" ]] || (( now - last_sample > 450 || now < last_sample )); then
    failures=0 high=0
elif (( now - last_sample < 240 )); then
    exit 0
fi

health=0
if curl --fail --silent --max-time 5 --noproxy '*' "$health_url" |
    python3 -c 'import json,sys; sys.exit(json.load(sys.stdin).get("status") != "ok")' 2>/dev/null; then
    health=1 failures=0
else
    failures=$((failures + 1))
fi
if (( anon + shmem >= 2304 * 1024 * 1024 && vm_available < 1536 * 1024 )); then
    high=$((high + 1))
else
    high=0
fi

save_state() {
    printf '%s %s %s %s %s %s\n' "$id" "$pid" "$now" "$failures" "$high" "$last_attempt" > "$state/status.tmp"
    mv -f -- "$state/status.tmp" "$state/status"
}
save_state
log "project=$project health=$health failures=$failures memory_pressure_samples=$high anon_mib=$((anon / 1048576)) file_mib=$((file / 1048576)) shmem_mib=$((shmem / 1048576)) host_available_mib=$((vm_available / 1024))"
if (( failures < 3 && high < 2 )); then
    exit 0
fi
if (( last_attempt > 0 && now - last_attempt < 1800 )); then
    log "project=$project restart cooldown active"
    exit 0
fi
if [[ -n "$required_mount" ]] && ! timeout 5 findmnt --noheadings --mountpoint "$required_mount" > /dev/null; then
    log "project=$project required storage is unavailable; restart deferred"
    exit 0
fi
if [[ "$(timeout 6 docker inspect --format "$format" "$id" 2>/dev/null)" != "$details" ]]; then
    exit 0
fi

last_attempt=$now
save_state
log "project=$project restarting Kikoto after failed_probes=$failures and memory_pressure_samples=$high"
if timeout 55 docker restart --time 30 "$id" > /dev/null; then
    log "project=$project Kikoto restarted; the next check verifies its response"
else
    log "project=$project Kikoto restart failed"
    exit 1
fi
