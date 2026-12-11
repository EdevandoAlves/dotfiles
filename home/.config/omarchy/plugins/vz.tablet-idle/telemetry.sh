#!/usr/bin/env bash
set -euo pipefail

# Coleta telemetria leve em 1 chamada: GPU NVIDIA (load/temp/VRAM/Watts),
# CPU (load/temp/Watts via RAPL), RAM e Watts geral estimado do PC.

CPU_STATE="/tmp/vz-tablet-idle-cpu-${UID}.prev"
RAPL_STATE="/tmp/vz-tablet-idle-rapl-${UID}.prev"
NET_STATE="/tmp/vz-tablet-idle-net-${UID}.prev"
RAPL_ENERGY="/sys/class/powercap/intel-rapl:0/energy_uj"
RAPL_MAX="/sys/class/powercap/intel-rapl:0/max_energy_range_uj"
SYSTEM_BASE_WATTS=35

# 1. CPU % via delta de /proc/stat
read -r _ u n s i iw irq sirq st _ < /proc/stat
total=$((u + n + s + i + iw + irq + sirq + st))
idle=$((i + iw))

cpu_pct=0
if [[ -f "${CPU_STATE}" ]]; then
  read -r prev_total prev_idle < "${CPU_STATE}" || true
  dt=$((total - ${prev_total:-0}))
  di=$((idle - ${prev_idle:-0}))
  if (( dt > 0 )); then
    cpu_pct=$(( (100 * (dt - di)) / dt ))
    (( cpu_pct < 0 )) && cpu_pct=0
    (( cpu_pct > 100 )) && cpu_pct=100
  fi
fi
printf '%s %s\n' "${total}" "${idle}" > "${CPU_STATE}"

# 2. CPU Package Watts via intel-rapl:0 (microjoules / tempo em nanossegundos)
cpu_watts=0
if [[ -r "${RAPL_ENERGY}" ]]; then
  now_uj="$(cat "${RAPL_ENERGY}" 2>/dev/null || echo 0)"
  now_ns="$(date +%s%N)"
  if [[ -f "${RAPL_STATE}" ]]; then
    read -r prev_uj prev_ns prev_w < "${RAPL_STATE}" || true
    duj=$((now_uj - ${prev_uj:-0}))
    if (( duj < 0 )) && [[ -r "${RAPL_MAX}" ]]; then
      max_uj="$(cat "${RAPL_MAX}" 2>/dev/null || echo 0)"
      duj=$((duj + max_uj))
    fi
    dns=$((now_ns - ${prev_ns:-0}))
    if (( dns > 100000000 && duj >= 0 )); then
      # Watts = (duj * 1000) / dns  (pois 1 J = 1e6 uJ e 1 s = 1e9 ns)
      cpu_watts=$(( (duj * 1000 + dns / 2) / dns ))
      (( cpu_watts < 0 )) && cpu_watts=0
      (( cpu_watts > 250 )) && cpu_watts=${prev_w:-0}
    else
      cpu_watts=${prev_w:-0}
    fi
  fi
  printf '%s %s %s\n' "${now_uj}" "${now_ns}" "${cpu_watts}" > "${RAPL_STATE}"
fi

# 3. CPU Temp (k10temp / coretemp / zenpower)
cpu_temp=0
for h in /sys/class/hwmon/hwmon*; do
  [[ -f "${h}/name" ]] || continue
  name="$(cat "${h}/name" 2>/dev/null || true)"
  if [[ "${name}" == "k10temp" || "${name}" == "coretemp" || "${name}" == "zenpower" ]]; then
    if [[ -f "${h}/temp1_input" ]]; then
      raw="$(cat "${h}/temp1_input" 2>/dev/null || echo 0)"
      cpu_temp=$(( raw / 1000 ))
      break
    fi
  fi
done

# 4. RAM (GiB e %) via /proc/meminfo
read -r ram_used_gb ram_total_gb ram_pct < <(awk '
  /^MemTotal:/     { t = $2 }
  /^MemAvailable:/ { a = $2 }
  END {
    u = t - a
    if (t <= 0) { print "0.0 0.0 0"; exit }
    printf "%.1f %.1f %d\n", u / 1048576, t / 1048576, int((u * 100 / t) + 0.5)
  }
' /proc/meminfo)

# 5. GPU NVIDIA via nvidia-smi
gpu_pct=0
gpu_temp=0
vram_used_gb="0.0"
vram_free_gb="8.0"
vram_total_gb="8.0"
vram_pct=0
gpu_watts=0

if command -v nvidia-smi >/dev/null 2>&1; then
  nv_out="$(nvidia-smi --query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw --format=csv,noheader,nounits 2>/dev/null | head -n 1 || true)"
  if [[ -n "${nv_out}" ]]; then
    read -r gpu_pct gpu_temp vram_used_gb vram_free_gb vram_total_gb vram_pct gpu_watts < <(awk -F',' '
      {
        gsub(/ /, "", $1); gsub(/ /, "", $2); gsub(/ /, "", $3); gsub(/ /, "", $4); gsub(/ /, "", $5)
        gu = int($1 + 0.5)
        gt = int($2 + 0.5)
        mu = ($3 + 0) / 1024.0
        mt = ($4 + 0) / 1024.0
        mf = mt - mu
        if (mf < 0) mf = 0
        mp = (mt > 0) ? int((mu * 100.0 / mt) + 0.5) : 0
        gw = int($5 + 0.5)
        printf "%d %d %.1f %.1f %.1f %d %d\n", gu, gt, mu, mf, mt, mp, gw
      }
    ' <<<"${nv_out}")
  fi
fi

# 6. Watts geral estimado do PC (GPU + CPU medidos + base placa-mãe/RAM/NVMe/fans)
pc_watts=$(( gpu_watts + cpu_watts + SYSTEM_BASE_WATTS ))

# 7. Rede física: soma RX/TX de /proc/net/dev para ifaces reais (ignora lo, docker*, br-*, veth*)
read -r net_rx net_tx < <(awk -F':' '
  $1 ~ /^[[:space:]]*(enp|eth|wlan|wlp)/ {
    split($2, a, " ")
    rx += a[1]
    tx += a[9]
  }
  END { printf "%d %d\n", rx + 0, tx + 0 }
' /proc/net/dev)

now_net_ns="$(date +%s%N)"
net_rx_mbps="0.0"
net_tx_mbps="0.0"
net_active="false"
if [[ -f "${NET_STATE}" ]]; then
  read -r prev_rx prev_tx prev_ns < "${NET_STATE}" || true
  drx=$((net_rx - ${prev_rx:-0}))
  dtx=$((net_tx - ${prev_tx:-0}))
  dns_net=$((now_net_ns - ${prev_ns:-0}))
  if (( dns_net > 100000000 && drx >= 0 && dtx >= 0 )); then
    read -r net_rx_mbps net_tx_mbps net_active < <(awk -v drx="${drx}" -v dtx="${dtx}" -v dns="${dns_net}" 'BEGIN {
      rx_bps = drx * 1e9 / dns
      tx_bps = dtx * 1e9 / dns
      act = (rx_bps >= 1048576 || tx_bps >= 1048576) ? "true" : "false"
      printf "%.1f %.1f %s\n", rx_bps / 1048576, tx_bps / 1048576, act
    }')
  fi
fi
printf '%d %d %s\n' "${net_rx}" "${net_tx}" "${now_net_ns}" > "${NET_STATE}"

printf '{"cpuPct":%d,"cpuTemp":%d,"cpuWatts":%d,"ramUsedGb":"%s","ramTotalGb":"%s","ramPct":%d,"gpuPct":%d,"gpuTemp":%d,"vramUsedGb":"%s","vramFreeGb":"%s","vramTotalGb":"%s","vramPct":%d,"gpuWatts":%d,"pcWatts":%d,"netRxMbps":"%s","netTxMbps":"%s","netActive":%s}\n' \
  "${cpu_pct}" "${cpu_temp}" "${cpu_watts}" "${ram_used_gb}" "${ram_total_gb}" "${ram_pct}" \
  "${gpu_pct}" "${gpu_temp}" "${vram_used_gb}" "${vram_free_gb}" "${vram_total_gb}" "${vram_pct}" "${gpu_watts}" "${pc_watts}" \
  "${net_rx_mbps}" "${net_tx_mbps}" "${net_active}"
