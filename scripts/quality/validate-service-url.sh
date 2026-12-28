#!/bin/sh
set -eu

url="${PINGLIDE_SERVICE_URL:-${1:-}}"
guidance="Hint: in Config/Local.xcconfig escape '//' as '\$()' (for example: PINGLIDE_SERVICE_URL = https:/\$()/service.example.com)."

fail() {
  echo "error: $1 $guidance" >&2
  exit 1
}

info_plist="${PINGLIDE_INFO_PLIST:-}"
if [ -n "$info_plist" ]; then
  if [ ! -f "$info_plist" ]; then
    fail "Info.plist was not found at '$info_plist'."
  fi
  configured="$(awk '/<key>PinGlideServiceURL<\/key>/{ getline; gsub(/^[ \t]+|[ \t]+$/, ""); print; exit }' "$info_plist")"
  if [ "$configured" != '<string>$(PINGLIDE_SERVICE_URL)</string>' ]; then
    fail "Info.plist PinGlideServiceURL must remain <string>\$(PINGLIDE_SERVICE_URL)</string> so the resolved build setting is validated and injected (found '$configured')."
  fi
fi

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

host=""
port=""
has_port=0

case "$rest" in
  \[*)
    after_bracket="${rest#*]}"
    if [ "$after_bracket" = "$rest" ]; then
      fail "PinGlideServiceURL has an unterminated IPv6 literal."
    fi
    host="${rest%"$after_bracket"}"
    interior="${host#\[}"
    interior="${interior%\]}"
    if [ -z "$interior" ] || ! printf '%s\n' "$interior" | awk '
      {
        value = $0
        if (value !~ /^[0-9A-Fa-f:]+$/ || index(value, ":::") > 0) exit 1
        halves = split(value, parts, "::")
        if (halves > 2) exit 1
        total = 0
        for (h = 1; h <= halves; h++) {
          if (parts[h] == "") {
            if (halves != 2) exit 1
            continue
          }
          count = split(parts[h], groups, ":")
          for (g = 1; g <= count; g++) {
            if (groups[g] !~ /^[0-9A-Fa-f]{1,4}$/) exit 1
            total++
          }
        }
        if (halves == 1 && total != 8) exit 1
        if (halves == 2 && total > 7) exit 1
        exit 0
      }
    '; then
      fail "PinGlideServiceURL has an invalid IPv6 host '$host'."
    fi
    case "$after_bracket" in
      "") ;;
      :*)
        has_port=1
        port="${after_bracket#:}"
        ;;
      *) fail "PinGlideServiceURL has unexpected characters after the IPv6 host." ;;
    esac
    ;;
  *)
    host="${rest%%:*}"
    if [ "$host" != "$rest" ]; then
      has_port=1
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
    case "$host" in
      *[!0-9.]*)
        ;;
      *)
        case "$host" in
          .*|*.|*..*)
            fail "PinGlideServiceURL has an invalid IPv4 host '$host'."
            ;;
        esac
        old_ifs="$IFS"
        IFS=.
        # shellcheck disable=SC2086
        set -- $host
        IFS="$old_ifs"
        if [ "$#" -ne 4 ]; then
          fail "PinGlideServiceURL has an invalid IPv4 host '$host'."
        fi
        for octet in "$@"; do
          case "$octet" in
            ""|*[!0-9]*|0?*)
              fail "PinGlideServiceURL has an invalid IPv4 host '$host'."
              ;;
          esac
          if [ "$octet" -gt 255 ]; then
            fail "PinGlideServiceURL has an invalid IPv4 host '$host'."
          fi
        done
        ;;
    esac
    ;;
esac

if [ "$has_port" -eq 1 ]; then
  if [ -z "$port" ] || ! printf '%s\n' "$port" | grep -Eq '^[1-9][0-9]{0,4}$' || [ "$port" -gt 65535 ]; then
    fail "PinGlideServiceURL has an invalid port '$port'."
  fi
fi

exit 0
