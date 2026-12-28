#!/bin/sh
set -eu

url="${PINGLIDE_SERVICE_URL:-${1:-}}"
guidance="Hint: in Config/Local.xcconfig escape '//' as '\$()' (for example: PINGLIDE_SERVICE_URL = https:/\$()/service.example.com)."

fail() {
  echo "error: $1 $guidance" >&2
  exit 1
}

# Empty PinGlideServiceURL is allowed for offline Debug/CI builds.
if [ -z "$url" ]; then
  exit 0
fi

newline='
'
carriage_return="$(printf '\r')"
case "$url" in
  *"$newline"*|*"$carriage_return"*)
    fail "PinGlideServiceURL must not contain whitespace."
    ;;
esac
if printf '%s' "$url" | grep -Eq '[[:space:]]'; then
  fail "PinGlideServiceURL must not contain whitespace."
fi

if [ "${url#https:}" != "$url" ] && [ "${url#https://}" = "$url" ]; then
  fail "PinGlideServiceURL '$url' is not a complete https:// origin (xcconfig treats '//' as a comment, truncating the value to 'https:')."
fi

case "$url" in
  https://*) ;;
  *) fail "PinGlideServiceURL must be an https:// origin (got '$url')." ;;
esac

rest="${url#https://}"

case "$rest" in
  *'@'*) fail "PinGlideServiceURL must not include userinfo." ;;
  *'?'*) fail "PinGlideServiceURL must be an origin without a query string." ;;
  *'#'*) fail "PinGlideServiceURL must be an origin without a fragment." ;;
esac

# Allow an optional single trailing slash (root path), reject any other path.
rest="${rest%/}"
case "$rest" in
  *'/'*) fail "PinGlideServiceURL must be an origin without a path." ;;
esac

host="${rest%%:*}"
port=""
if [ "$host" != "$rest" ]; then
  port="${rest#*:}"
fi

if [ -z "$host" ]; then
  fail "PinGlideServiceURL is missing a host."
fi
if [ "${#host}" -gt 253 ]; then
  fail "PinGlideServiceURL host is too long."
fi
if ! printf '%s\n' "$host" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$'; then
  fail "PinGlideServiceURL has an invalid host '$host'."
fi

if [ "$host" != "$rest" ]; then
  if [ -z "$port" ] || ! printf '%s\n' "$port" | grep -Eq '^[1-9][0-9]{0,4}$' || [ "$port" -gt 65535 ]; then
    fail "PinGlideServiceURL has an invalid port '$port'."
  fi
fi

exit 0
