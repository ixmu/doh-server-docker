#!/bin/bash
set -euo pipefail
umask 027

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

validate_text() {
  name=$1
  value=$2

  [ -n "$value" ] || die "请设置 ${name}"
  case "$value" in
    -*|*[[:space:]]*) die "${name} 包含不允许的字符" ;;
  esac
}

validate_path() {
  name=$1
  value=$2

  [ -n "$value" ] || die "请设置 ${name}"
  case "$value" in
    /*) ;;
    *) die "${name} 必须是绝对路径" ;;
  esac
}

validate_digits() {
  name=$1
  value=$2

  case "$value" in
    ''|*[!0-9]*) die "${name} 必须是非负整数" ;;
  esac
}

validate_port() {
  name=$1
  value=$2

  case "$value" in
    [1-9]|[1-9][0-9]|[1-9][0-9][0-9]|[1-9][0-9][0-9][0-9]|[1-9][0-9][0-9][0-9][0-9]) ;;
    *) die "${name} 必须是 1-65535 的整数" ;;
  esac

  [ "$value" -le 65535 ] || die "${name} 必须是 1-65535 的整数"
}

terminate_children() {
  for pid in "${doh_proxy_pid:-}" "${balancer_pid:-}"; do
    [ -n "$pid" ] || continue

    if ! kill -TERM "$pid" 2>/dev/null; then
      if ! kill -0 "$pid" 2>/dev/null; then
        wait "$pid" 2>/dev/null || true
      fi
      continue
    fi

    attempt=0
    while kill -0 "$pid" 2>/dev/null; do
      if [ "$attempt" -ge 20 ]; then
        kill -KILL "$pid" 2>/dev/null || true
        break
      fi
      attempt=$((attempt + 1))
      sleep 0.1
    done

    wait "$pid" 2>/dev/null || true
  done
}

stop_children() {
  status=$1
  trap - INT TERM
  terminate_children
  exit "$status"
}

wait_for_balancer() {
  attempt=0
  while [ "$attempt" -lt 50 ]; do
    if ! kill -0 "$balancer_pid" 2>/dev/null; then
      wait "$balancer_pid" 2>/dev/null || true
      die "多上游负载均衡器启动失败"
    fi

    if (exec 3<>/dev/tcp/127.0.0.1/5353) 2>/dev/null; then
      exec 3>&-
      return 0
    fi

    attempt=$((attempt + 1))
    sleep 0.1
  done

  die "多上游负载均衡器未能在 127.0.0.1:5353 就绪"
}

run_with_balancer() {
  dnsdist --config /dev/null --supervised --disable-syslog \
    --local 127.0.0.1:5353 \
    "${upstreams[@]}" &
  balancer_pid=$!

  wait_for_balancer

  /usr/local/bin/doh-proxy "$@" &
  doh_proxy_pid=$!

  trap 'stop_children 130' INT
  trap 'stop_children 143' TERM

  exited_pid=""
  if wait -n -p exited_pid "$doh_proxy_pid" "$balancer_pid"; then
    status=0
  else
    status=$?
  fi

  if [ "$exited_pid" = "$balancer_pid" ] && [ "$status" -eq 0 ]; then
    status=1
  fi

  trap - INT TERM
  terminate_children
  exit "$status"
}

run_doh_proxy() {
  /usr/local/bin/doh-proxy "$@" &
  doh_proxy_pid=$!

  trap 'stop_children 130' INT
  trap 'stop_children 143' TERM

  if wait "$doh_proxy_pid"; then
    status=0
  else
    status=$?
  fi

  trap - INT TERM
  exit "$status"
}

tls_cert_path="${DOH_TLS_CERT_PATH:-}"
tls_cert_key_path="${DOH_TLS_CERT_KEY_PATH:-}"

if [ -n "$tls_cert_path" ] || [ -n "$tls_cert_key_path" ]; then
  [ -n "$tls_cert_path" ] || die "启用独立 HTTPS 时必须设置 DOH_TLS_CERT_PATH"
  [ -n "$tls_cert_key_path" ] || die "启用独立 HTTPS 时必须设置 DOH_TLS_CERT_KEY_PATH"

  validate_path DOH_TLS_CERT_PATH "$tls_cert_path"
  validate_path DOH_TLS_CERT_KEY_PATH "$tls_cert_key_path"
  [ -f "$tls_cert_path" ] && [ -r "$tls_cert_path" ] ||
    die "DOH_TLS_CERT_PATH 必须是可读文件"
  [ -f "$tls_cert_key_path" ] && [ -r "$tls_cert_key_path" ] ||
    die "DOH_TLS_CERT_KEY_PATH 必须是可读文件"

  listen_address="${DOH_LISTEN_ADDRESS:-0.0.0.0:8443}"
else
  listen_address="${DOH_LISTEN_ADDRESS:-0.0.0.0:3000}"
fi

hostname="${DOH_HOSTNAME:-}"
server_address="${DOH_SERVER_ADDRESS:-9.9.9.9:53}"
query_path="${DOH_PATH:-/dns-query}"

validate_text DOH_HOSTNAME "$hostname"
validate_text DOH_SERVER_ADDRESS "$server_address"
validate_text DOH_LISTEN_ADDRESS "$listen_address"
validate_text DOH_PATH "$query_path"
case "$query_path" in
  /*) ;;
  *) die "DOH_PATH 必须以 / 开头" ;;
esac

case "$server_address" in
  ,*|*,|*,,*) die "DOH_SERVER_ADDRESS 包含空的 DNS 上游地址" ;;
esac
IFS=',' read -r -a upstreams <<< "$server_address"
for upstream in "${upstreams[@]}"; do
  validate_text DOH_SERVER_ADDRESS "$upstream"
done

doh_server_address=${upstreams[0]}
if [ "${#upstreams[@]}" -gt 1 ]; then
  doh_server_address="127.0.0.1:5353"
fi

set -- \
  -H "$hostname" \
  -u "$doh_server_address" \
  -l "${listen_address}" \
  -p "$query_path"

if [ -n "${DOH_PUBLIC_ADDRESS:-}" ]; then
  validate_text DOH_PUBLIC_ADDRESS "$DOH_PUBLIC_ADDRESS"
  set -- "$@" -g "$DOH_PUBLIC_ADDRESS"
fi

if [ -n "${DOH_PUBLIC_PORT:-}" ]; then
  validate_port DOH_PUBLIC_PORT "$DOH_PUBLIC_PORT"
  set -- "$@" -j "$DOH_PUBLIC_PORT"
fi

if [ -n "$tls_cert_path" ]; then
  set -- "$@" -i "$tls_cert_path"
fi

if [ -n "$tls_cert_key_path" ]; then
  set -- "$@" -I "$tls_cert_key_path"
fi

if [ -n "${DOH_MAX_CLIENTS:-}" ]; then
  validate_digits DOH_MAX_CLIENTS "$DOH_MAX_CLIENTS"
  set -- "$@" -c "$DOH_MAX_CLIENTS"
fi

if [ -n "${DOH_MAX_CONCURRENT:-}" ]; then
  validate_digits DOH_MAX_CONCURRENT "$DOH_MAX_CONCURRENT"
  set -- "$@" -C "$DOH_MAX_CONCURRENT"
fi

if [ -n "${DOH_TIMEOUT:-}" ]; then
  validate_digits DOH_TIMEOUT "$DOH_TIMEOUT"
  set -- "$@" -t "$DOH_TIMEOUT"
fi

if [ "${#upstreams[@]}" -gt 1 ]; then
  run_with_balancer "$@"
fi

run_doh_proxy "$@"
