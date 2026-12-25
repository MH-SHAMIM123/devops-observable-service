#!/usr/bin/env bash
set -euo pipefail

# Default configuration
CPU_WARN_THRESHOLD=80
MEM_WARN_THRESHOLD=85
DISK_WARN_THRESHOLD=80
CRITICAL_OFFSET=10
LOG_FILE="./health_log.txt"
MAX_LOG_KB=1024
OUTPUT_JSON=false
MAX_LOG_BACKUPS=3

usage() {
  cat <<'EOF'
Usage: system_health.sh [OPTIONS]

Collect Linux system health metrics (CPU, memory, real disk filesystems,
load average, and top 5 memory-consuming processes), evaluate thresholds,
rotate and append to a log file, and exit with a status code.

Options:
  --cpu <percent>              CPU usage warning threshold (0-100, default: 80)
  --mem <percent>              Memory usage warning threshold (0-100, default: 85)
  --disk <percent>             Disk usage warning threshold (0-100, default: 80)
  --critical-offset <percent>  Offset added to warning thresholds for CRITICAL
                               severity (0-100, default: 10; capped at 100).
                               Example: --disk 80 --critical-offset 10 means
                               >= 80% is WARNING (exit 1) and >= 90% is CRITICAL (exit 2).
  --log-file <path>            Path to log file (default: ./health_log.txt)
  --max-log-kb <kb>            Max log file size in KB before rotating
                               (positive integer, default: 1024; keeps 3 backups)
  --json                       Output valid JSON to stdout and append JSON line
                               to log file instead of human-readable text
  -h, --help                   Show this help message and exit

Exit Codes:
  0  Healthy  (all metrics below warning thresholds)
  1  Warning  (one or more metrics >= warning threshold, none critical)
  2  Critical (one or more metrics >= warning threshold + critical offset)
EOF
}

is_non_negative_int() {
  [[ "${1}" =~ ^[0-9]+$ ]]
}

validate_percent() {
  local name="${1}"
  local value="${2}"
  if ! is_non_negative_int "${value}" || ((value > 100)); then
    printf 'Error: %s must be an integer between 0 and 100 (got "%s")\n' "${name}" "${value}" >&2
    exit 1
  fi
}

validate_positive_int() {
  local name="${1}"
  local value="${2}"
  if ! is_non_negative_int "${value}" || ((value == 0)); then
    printf 'Error: %s must be a positive integer (got "%s")\n' "${name}" "${value}" >&2
    exit 1
  fi
}

require_value() {
  local flag="${1}"
  local count="${2}"
  if ((count < 2)); then
    printf 'Error: %s requires a value\n' "${flag}" >&2
    exit 1
  fi
}

parse_args() {
  while (($# > 0)); do
    case "${1}" in
      --cpu)
        require_value "${1}" "$#"
        validate_percent "--cpu" "${2}"
        CPU_WARN_THRESHOLD="${2}"
        shift 2
        ;;
      --mem)
        require_value "${1}" "$#"
        validate_percent "--mem" "${2}"
        MEM_WARN_THRESHOLD="${2}"
        shift 2
        ;;
      --disk)
        require_value "${1}" "$#"
        validate_percent "--disk" "${2}"
        DISK_WARN_THRESHOLD="${2}"
        shift 2
        ;;
      --critical-offset)
        require_value "${1}" "$#"
        validate_percent "--critical-offset" "${2}"
        CRITICAL_OFFSET="${2}"
        shift 2
        ;;
      --log-file)
        require_value "${1}" "$#"
        if [[ -z "${2}" ]]; then
          printf 'Error: --log-file must not be empty\n' >&2
          exit 1
        fi
        LOG_FILE="${2}"
        shift 2
        ;;
      --max-log-kb)
        require_value "${1}" "$#"
        validate_positive_int "--max-log-kb" "${2}"
        MAX_LOG_KB="${2}"
        shift 2
        ;;
      --json)
        OUTPUT_JSON=true
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *)
        printf 'Error: Unknown option "%s"\n' "${1}" >&2
        printf 'Run "%s --help" for usage.\n' "$0" >&2
        exit 1
        ;;
    esac
  done
}

json_escape() {
  local input="${1}"
  input="${input//\\/\\\\}"
  input="${input//\"/\\\"}"
  input="${input//$'\n'/\\n}"
  input="${input//$'\r'/\\r}"
  input="${input//$'\t'/\\t}"
  printf '%s' "${input}"
}

critical_threshold() {
  local warn="${1}"
  local crit=$((warn + CRITICAL_OFFSET))
  if ((crit > 100)); then
    crit=100
  fi
  printf '%d' "${crit}"
}

rotate_log_if_needed() {
  local log_path="${1}"
  local max_kb="${2}"
  local log_dir
  log_dir="$(dirname "${log_path}")"

  if [[ ! -d "${log_dir}" ]]; then
    mkdir -p "${log_dir}"
  fi

  if [[ ! -f "${log_path}" ]]; then
    return 0
  fi

  local size_bytes
  size_bytes="$(wc -c <"${log_path}" | tr -d '[:space:]')"
  local max_bytes=$((max_kb * 1024))

  if ((size_bytes < max_bytes)); then
    return 0
  fi

  local i
  for ((i = MAX_LOG_BACKUPS; i >= 1; i--)); do
    if ((i == 1)); then
      if [[ -f "${log_path}" ]]; then
        mv -f "${log_path}" "${log_path}.1"
      fi
    else
      local prev=$((i - 1))
      if [[ -f "${log_path}.${prev}" ]]; then
        mv -f "${log_path}.${prev}" "${log_path}.${i}"
      fi
    fi
  done
}

get_cpu_usage() {
  if [[ ! -r /proc/stat ]]; then
    printf '0'
    return 0
  fi

  local cpu_line1 cpu_line2
  read -r cpu_line1 </proc/stat
  sleep 0.5
  read -r cpu_line2 </proc/stat

  awk -v l1="${cpu_line1}" -v l2="${cpu_line2}" '
    BEGIN {
      split(l1, a, " ")
      split(l2, b, " ")
      idle1 = a[5] + a[6]
      idle2 = b[5] + b[6]
      total1 = 0
      total2 = 0
      for (i = 2; i <= length(a); i++) total1 += a[i]
      for (i = 2; i <= length(b); i++) total2 += b[i]
      dt = total2 - total1
      di = idle2 - idle1
      if (dt <= 0) {
        print 0
      } else {
        usage = int(((dt - di) * 100 / dt) + 0.5)
        if (usage < 0) usage = 0
        if (usage > 100) usage = 100
        print usage
      }
    }
  '
}

get_memory_info() {
  # Outputs: "<used_mb> <total_mb> <percent>"
  if [[ -r /proc/meminfo ]]; then
    awk '
      /^MemTotal:/ { total_kb = $2 }
      /^MemAvailable:/ { avail_kb = $2 }
      /^MemFree:/ { free_kb = $2 }
      /^Buffers:/ { buffers_kb = $2 }
      /^Cached:/ { cached_kb = $2 }
      END {
        if (total_kb <= 0) {
          print "0 0 0"
          exit
        }
        if (avail_kb == 0 && (free_kb > 0 || buffers_kb > 0 || cached_kb > 0)) {
          avail_kb = free_kb + buffers_kb + cached_kb
        }
        used_kb = total_kb - avail_kb
        if (used_kb < 0) used_kb = 0
        used_mb = int((used_kb / 1024) + 0.5)
        total_mb = int((total_kb / 1024) + 0.5)
        pct = int((used_kb * 100 / total_kb) + 0.5)
        printf "%d %d %d\n", used_mb, total_mb, pct
      }
    ' /proc/meminfo
    return 0
  fi

  printf '0 0 0\n'
}

get_load_average() {
  # Outputs: "<1m> <5m> <15m>"
  if [[ -r /proc/loadavg ]]; then
    awk '{ printf "%s %s %s\n", $1, $2, $3 }' /proc/loadavg
    return 0
  fi

  printf '0.00 0.00 0.00\n'
}

is_virtual_fstype() {
  local fstype="${1}"
  case "${fstype}" in
    tmpfs | devtmpfs | squashfs | overlay | proc | sysfs | cgroup | cgroup2 | \
      devpts | mqueue | shm | debugfs | tracefs | securityfs | pstore | \
      efivarfs | nsfs | fusectl | configfs | hugetlbfs | autofs | binfmt_misc | \
      bpf | rpc_pipefs | ramfs | fuse.lxcfs | iso9660 | fakeowner)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

collect_disks() {
  # Emits lines: "<mountpoint>|<filesystem>|<use_pct>|<used_kb>|<total_kb>"
  local -a seen_mounts=()
  local dev mount fstype _rest
  local df_line df_fs df_total df_used _df_avail df_pct df_mount
  local found_any=false

  if [[ -r /proc/mounts ]]; then
    while read -r dev mount fstype _rest; do
      if is_virtual_fstype "${fstype}"; then
        continue
      fi
      # Skip pseudo devices without a slash unless root-backed mount
      if [[ "${dev}" != /* && "${dev}" != *:* ]]; then
        continue
      fi

      local already_seen=false
      local existing
      for existing in "${seen_mounts[@]+"${seen_mounts[@]}"}"; do
        if [[ "${existing}" == "${mount}" ]]; then
          already_seen=true
          break
        fi
      done
      if [[ "${already_seen}" == true ]]; then
        continue
      fi
      seen_mounts+=("${mount}")

      if df_line="$(df -Pk "${mount}" 2>/dev/null | awk 'NR==2 {print $1, $2, $3, $4, $5, $6}')"; then
        if [[ -z "${df_line}" ]]; then
          continue
        fi
        read -r df_fs df_total df_used _df_avail df_pct df_mount <<<"${df_line}"
        df_pct="${df_pct%\%}"
        if ! is_non_negative_int "${df_pct}"; then
          continue
        fi
        local df_already_seen=false
        for existing in "${seen_mounts[@]+"${seen_mounts[@]}"}"; do
          if [[ "${existing}" == "df:${df_mount}" ]]; then
            df_already_seen=true
            break
          fi
        done
        if [[ "${df_already_seen}" == true ]]; then
          continue
        fi
        seen_mounts+=("df:${df_mount}")
        printf '%s|%s|%s|%s|%s\n' "${df_mount}" "${df_fs}" "${df_pct}" "${df_used}" "${df_total}"
        found_any=true
      fi
    done </proc/mounts
  fi

  if [[ "${found_any}" == false ]]; then
    while read -r df_fs df_total df_used _df_avail df_pct df_mount; do
      [[ -z "${df_fs}" ]] && continue
      df_pct="${df_pct%\%}"
      if ! is_non_negative_int "${df_pct}"; then
        continue
      fi
      printf '%s|%s|%s|%s|%s\n' "${df_mount}" "${df_fs}" "${df_pct}" "${df_used}" "${df_total}"
    done < <(df -Pk / 2>/dev/null | awk 'NR>1 {print $1, $2, $3, $4, $5, $6}')
  fi
}

get_top_processes() {
  # Emits up to 5 lines: "<pid>|<mem_label>|<command>"
  local output=""
  if output="$(ps -eo pid,rss,pmem,comm --sort=-rss 2>/dev/null | awk 'NR>1 && NR<=6 { printf "%s|%.1f%% (%d KB)|%s\n", $1, $3, $2, $4 }')" && [[ -n "${output}" ]]; then
    printf '%s\n' "${output}"
    return 0
  fi

  # Fallback for BusyBox ps (Alpine Linux)
  if output="$(ps -o pid,rss,comm 2>/dev/null | awk 'NR>1 { print $1, $2, $3 }' | sort -k2,2nr | head -n 5 | awk '{ printf "%s|%d KB|%s\n", $1, $2, $3 }')" && [[ -n "${output}" ]]; then
    printf '%s\n' "${output}"
    return 0
  fi

  if output="$(ps -o pid,comm 2>/dev/null | awk 'NR>1 && NR<=6 { printf "%s|n/a|%s\n", $1, $2 }')" && [[ -n "${output}" ]]; then
    printf '%s\n' "${output}"
    return 0
  fi
}

main() {
  parse_args "$@"

  local timestamp
  timestamp="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  local hostname_val
  hostname_val="$(hostname 2>/dev/null || printf 'unknown')"

  local cpu_pct mem_used_mb mem_total_mb mem_pct load_1m load_5m load_15m
  cpu_pct="$(get_cpu_usage)"
  read -r mem_used_mb mem_total_mb mem_pct <<<"$(get_memory_info)"
  read -r load_1m load_5m load_15m <<<"$(get_load_average)"

  local cpu_crit mem_crit disk_crit
  cpu_crit="$(critical_threshold "${CPU_WARN_THRESHOLD}")"
  mem_crit="$(critical_threshold "${MEM_WARN_THRESHOLD}")"
  disk_crit="$(critical_threshold "${DISK_WARN_THRESHOLD}")"

  local -a alerts=()
  local exit_code=0

  record_alert() {
    local severity="${1}"
    local msg="${2}"
    alerts+=("[${severity}] ${msg}")
    if [[ "${severity}" == "CRITICAL" ]]; then
      exit_code=2
    elif ((exit_code < 1)); then
      exit_code=1
    fi
  }

  if ((cpu_pct >= cpu_crit)); then
    record_alert "CRITICAL" "CPU usage is ${cpu_pct}% (critical threshold: ${cpu_crit}%)"
  elif ((cpu_pct >= CPU_WARN_THRESHOLD)); then
    record_alert "WARNING" "CPU usage is ${cpu_pct}% (warning threshold: ${CPU_WARN_THRESHOLD}%)"
  fi

  if ((mem_pct >= mem_crit)); then
    record_alert "CRITICAL" "Memory usage is ${mem_pct}% (${mem_used_mb}MB/${mem_total_mb}MB, critical threshold: ${mem_crit}%)"
  elif ((mem_pct >= MEM_WARN_THRESHOLD)); then
    record_alert "WARNING" "Memory usage is ${mem_pct}% (${mem_used_mb}MB/${mem_total_mb}MB, warning threshold: ${MEM_WARN_THRESHOLD}%)"
  fi

  local -a disk_entries=()
  local line
  while IFS= read -r line; do
    [[ -z "${line}" ]] && continue
    disk_entries+=("${line}")
    local d_mount d_fs d_pct _d_used _d_total
    IFS='|' read -r d_mount d_fs d_pct _d_used _d_total <<<"${line}"
    if ((d_pct >= disk_crit)); then
      record_alert "CRITICAL" "Disk usage on ${d_mount} (${d_fs}) is ${d_pct}% (critical threshold: ${disk_crit}%)"
    elif ((d_pct >= DISK_WARN_THRESHOLD)); then
      record_alert "WARNING" "Disk usage on ${d_mount} (${d_fs}) is ${d_pct}% (warning threshold: ${DISK_WARN_THRESHOLD}%)"
    fi
  done < <(collect_disks)

  local -a proc_entries=()
  while IFS= read -r line; do
    [[ -z "${line}" ]] && continue
    proc_entries+=("${line}")
  done < <(get_top_processes)

  local status="healthy"
  if ((exit_code == 2)); then
    status="critical"
  elif ((exit_code == 1)); then
    status="warning"
  fi

  rotate_log_if_needed "${LOG_FILE}" "${MAX_LOG_KB}"

  if [[ "${OUTPUT_JSON}" == true ]]; then
    local disks_json=""
    local first=true
    local entry
    for entry in "${disk_entries[@]+"${disk_entries[@]}"}"; do
      local d_mount d_fs d_pct d_used d_total
      IFS='|' read -r d_mount d_fs d_pct d_used d_total <<<"${entry}"
      if [[ "${first}" == true ]]; then
        first=false
      else
        disks_json+=","
      fi
      disks_json+="$(printf '{"mount":"%s","filesystem":"%s","usage_percent":%d,"used_kb":%d,"total_kb":%d}' \
        "$(json_escape "${d_mount}")" \
        "$(json_escape "${d_fs}")" \
        "${d_pct}" \
        "${d_used}" \
        "${d_total}")"
    done

    local procs_json=""
    first=true
    for entry in "${proc_entries[@]+"${proc_entries[@]}"}"; do
      local p_pid p_mem p_cmd
      IFS='|' read -r p_pid p_mem p_cmd <<<"${entry}"
      if [[ "${first}" == true ]]; then
        first=false
      else
        procs_json+=","
      fi
      procs_json+="$(printf '{"pid":%s,"memory":"%s","command":"%s"}' \
        "${p_pid}" \
        "$(json_escape "${p_mem}")" \
        "$(json_escape "${p_cmd}")")"
    done

    local alerts_json=""
    first=true
    local alert
    for alert in "${alerts[@]+"${alerts[@]}"}"; do
      if [[ "${first}" == true ]]; then
        first=false
      else
        alerts_json+=","
      fi
      alerts_json+="\"$(json_escape "${alert}")\""
    done

    local json_payload
    json_payload="$(printf '{"timestamp":"%s","hostname":"%s","status":"%s","exit_code":%d,"cpu":{"usage_percent":%d,"warn_threshold":%d,"critical_threshold":%d},"memory":{"used_mb":%d,"total_mb":%d,"usage_percent":%d,"warn_threshold":%d,"critical_threshold":%d},"load_average":{"1m":%s,"5m":%s,"15m":%s},"disks":[%s],"top_processes":[%s],"alerts":[%s]}' \
      "$(json_escape "${timestamp}")" \
      "$(json_escape "${hostname_val}")" \
      "${status}" \
      "${exit_code}" \
      "${cpu_pct}" \
      "${CPU_WARN_THRESHOLD}" \
      "${cpu_crit}" \
      "${mem_used_mb}" \
      "${mem_total_mb}" \
      "${mem_pct}" \
      "${MEM_WARN_THRESHOLD}" \
      "${mem_crit}" \
      "${load_1m}" \
      "${load_5m}" \
      "${load_15m}" \
      "${disks_json}" \
      "${procs_json}" \
      "${alerts_json}")"

    printf '%s\n' "${json_payload}"
    printf '%s\n' "${json_payload}" >>"${LOG_FILE}"
  else
    local report=""
    report+="$(printf '[%s] host=%s status=%s exit_code=%d\n' "${timestamp}" "${hostname_val}" "${status}" "${exit_code}")"$'\n'
    report+="$(printf '  CPU Usage    : %d%% (warn: %d%%, crit: %d%%)\n' "${cpu_pct}" "${CPU_WARN_THRESHOLD}" "${cpu_crit}")"$'\n'
    report+="$(printf '  Memory Usage : %d%% (%dMB / %dMB) (warn: %d%%, crit: %d%%)\n' "${mem_pct}" "${mem_used_mb}" "${mem_total_mb}" "${MEM_WARN_THRESHOLD}" "${mem_crit}")"$'\n'
    report+="$(printf '  Load Average : %s (1m), %s (5m), %s (15m)\n' "${load_1m}" "${load_5m}" "${load_15m}")"$'\n'
    report+="  Disk Usage   :"$'\n'
    local entry
    for entry in "${disk_entries[@]+"${disk_entries[@]}"}"; do
      local d_mount d_fs d_pct d_used d_total
      IFS='|' read -r d_mount d_fs d_pct d_used d_total <<<"${entry}"
      report+="$(printf '    - %-20s (%s): %d%% (%dKB / %dKB)\n' "${d_mount}" "${d_fs}" "${d_pct}" "${d_used}" "${d_total}")"$'\n'
    done
    report+="  Top 5 Processes by Memory:"$'\n'
    for entry in "${proc_entries[@]+"${proc_entries[@]}"}"; do
      local p_pid p_mem p_cmd
      IFS='|' read -r p_pid p_mem p_cmd <<<"${entry}"
      report+="$(printf '    - PID %-6s | %-18s | %s\n' "${p_pid}" "${p_mem}" "${p_cmd}")"$'\n'
    done

    if ((${#alerts[@]} > 0)); then
      local alert
      for alert in "${alerts[@]}"; do
        report+="${alert}"$'\n'
      done
    else
      report+="[OK] All monitored metrics are within configured thresholds."$'\n'
    fi

    printf '%s' "${report}"
    printf '%s' "${report}" >>"${LOG_FILE}"
  fi

  exit "${exit_code}"
}

main "$@"
