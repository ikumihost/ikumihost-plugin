#!/bin/sh
# IkumiHost file transfer script, version 1.
#
#   sh ikumihost.sh sync     CODE FOLDER [SUBFOLDER]   upload what changed, then publish
#   sh ikumihost.sh upload   CODE FOLDER FILE...       upload only these files, then publish
#   sh ikumihost.sh download CODE FOLDER [--replace]   copy the website into FOLDER
#
# CODE is the transfer code an IkumiHost tool returned. FILE and SUBFOLDER are
# paths inside FOLDER, like images/photo.jpg.
#
# What it does and doesn't do:
# - It talks to two addresses only, both written below.
# - The server answers with data (file names, upload fields). Nothing the server
#   sends is ever run as a command.
# - sync and upload only read FOLDER. They send a file only if this script put it
#   in the list itself, so the server can't ask for any other file.
# - download only writes inside FOLDER, and keeps a local file that differs
#   unless --replace is given.
# - Hidden files are never sent, except the public .well-known folder.

API='https://mcp.ikumihost.com/u'      # lists, plans and publishing
FILES='https://files.ikumihost.com/'   # the files themselves
FORMAT='IKUMIHOST 1'                   # first line of every plan
PARALLEL=8                             # uploads at the same time
STOP_AFTER=8                           # failures in a row before giving up

[ -z "${ZSH_VERSION:-}" ] || emulate sh   # in case it's started with zsh
TAB=$(printf '\t')
NL='
'

die() { echo "FAIL $*"; exit 1; }

# --- Small helpers ---------------------------------------------------------

if command -v md5sum >/dev/null 2>&1; then md5_of() { md5sum < "$1" | cut -c1-32; }
elif command -v md5 >/dev/null 2>&1; then md5_of() { md5 -q < "$1"; }
elif command -v openssl >/dev/null 2>&1; then md5_of() { openssl md5 -r < "$1" | cut -c1-32; }
else die "no MD5 tool found (md5sum, md5 or openssl)"; fi

# Text from the server is only ever printed, without control characters.
say() { printf '%s\n' "$1" | LC_ALL=C tr -d '\000-\010\013-\037\177'; }

no_connection() {
  echo "No connection to IkumiHost. This command needs network access to mcp.ikumihost.com and files.ikumihost.com."
  echo "If you can request network access for a command, request it and run this same command again. Otherwise the user has to allow it: https://ikumihost.com/help/allow-internet"
}

# A path must stay inside the website folder: relative, no "..", one line.
safe_path() {
  case "$1" in
    ''|/*|*"$TAB"*|*"$NL"*) return 1 ;;
  esac
  case "/$1/" in
    */../*|*/./*|*//*) return 1 ;;
  esac
  return 0
}

# Hidden = any part of the path starts with a dot, except a .well-known folder
# at the top.
hidden() {
  case "/${1#.well-known/}" in */.*) return 0 ;; esac
  return 1
}

# True if a folder on the way to PATH is really a link to somewhere else.
through_link() {
  walk=$ROOT; left=$1
  while [ "$left" != "${left#*/}" ]; do
    walk="$walk/${left%%/*}"; left=${left#*/}
    [ ! -L "$walk" ] || return 0
  done
  return 1
}

# ask STEP [DATA_FILE]: sends a request to IkumiHost, leaves the answer in
# $TMP/answer and the HTTP status in $STATUS. Prints what went wrong.
ask() {
  : > "$TMP/answer"
  STATUS=$(curl -sS --connect-timeout 10 -m 120 -o "$TMP/answer" -w '%{http_code}' \
    -X POST -H 'Content-Type: text/plain; charset=utf-8' \
    --data-binary "@${2:-/dev/null}" "$API/$CODE.$1" 2>"$TMP/error")
  [ "$STATUS" = 200 ] && return 0
  if [ "${STATUS:-000}" = 000 ]; then
    say "$(head -n 1 "$TMP/error")"
    no_connection
  elif [ -s "$TMP/answer" ] && [ "$(head -c 1 "$TMP/answer")" != '<' ]; then
    say "$(head -c 4000 "$TMP/answer")"
  else
    echo "IkumiHost couldn't answer (HTTP $STATUS). Try this same command again in a minute."
  fi
  return 1
}

# get_plan STEP [DATA_FILE]: asks for a plan and checks it's one we understand.
get_plan() {
  ask "$1" "${2:-}" || die "nothing was transferred (see above)."
  mv "$TMP/answer" "$TMP/plan"
  [ "$(head -n 1 "$TMP/plan")" = "$FORMAT" ] ||
    die "nothing was transferred: this version of the IkumiHost plugin is out of date. Update the plugin, then try again in a new chat."
}

# --- Plan format -----------------------------------------------------------
# One record per line, fields separated by tabs, "-" for an empty field:
#   SAY      text                                    print this line
#   AUTH     token  credential  date  cache-tag      shared by every upload
#   PUT      path  key  content-type  cache-control  policy  signature
#   GET      path  address-on-files-host  md5  original-md5
#   PUBLISH  yes                                     publish after the uploads
#   AFTER    text                                    print this at the end
#   EXIT     1                                       finish with this exit code
# Unknown records are ignored.

# read_plan: prints the SAY lines and keeps the rest for later.
read_plan() {
  : > "$TMP/after"; PUBLISH=''; TOKEN=''; CREDENTIAL=''; DATE=''; TAG=''; CODE_AT_END=0
  while IFS="$TAB" read -r kind a b c d rest <&3; do
    case "$kind" in
      SAY) say "$a" ;;
      AUTH) TOKEN=$a; CREDENTIAL=$b; DATE=$c; TAG=$d ;;
      PUBLISH) PUBLISH=$a ;;
      AFTER) printf '%s\n' "$a" >> "$TMP/after" ;;
      EXIT) CODE_AT_END=1 ;;
    esac
  done 3< "$TMP/plan"
}

finish() {
  [ ! -s "$TMP/after" ] || say "$(cat "$TMP/after")"
  exit "$CODE_AT_END"
}

# --- Uploading -------------------------------------------------------------

# list_file PATH: adds one line "md5 size path" to the list we send.
list_file() {
  m=''; s=''
  if [ -r "$ROOT/$1" ]; then
    m=$(md5_of "$ROOT/$1"); s=$(wc -c < "$ROOT/$1" | tr -d ' ')
  fi
  printf '%s %s %s\n' "${m:-ERR}" "${s:-0}" "$1" >> "$TMP/list"
  printf '%s\n' "$1" >> "$TMP/names"
}

# send_file: uploads one file. Returns 0 = sent, 1 = refused, 2 = connection trouble.
send_file() { # file key type cache policy signature
  http=$(curl -sS --connect-timeout 10 --speed-limit 1024 --speed-time 30 -m 600 \
    -o /dev/null -w '%{http_code}' -X POST "$FILES" \
    --form-string "key=$2" \
    --form-string "Content-Type=$3" \
    --form-string "Cache-Control=$4" \
    --form-string "x-amz-meta-cache-tag=$TAG" \
    --form-string "x-amz-security-token=$TOKEN" \
    --form-string "x-amz-algorithm=AWS4-HMAC-SHA256" \
    --form-string "x-amz-credential=$CREDENTIAL" \
    --form-string "x-amz-date=$DATE" \
    --form-string "policy=$5" \
    --form-string "x-amz-signature=$6" \
    -F 'file=@-' < "$ROOT/$1" 2>/dev/null)
  case "${http:-000}" in
    204) echo "OK   $1"; return 0 ;;
    000|429|500|502|503|504)
      [ -z "$LAST_TRY" ] || echo "FAIL $1 (HTTP ${http:-000})"
      return 2 ;;
    *) echo "FAIL $1 (HTTP $http)"; return 1 ;;
  esac
}

# Waits for the running group and counts what went wrong.
wait_group() {
  trouble=''
  for job in $JOBS; do
    wait "${job%%:*}"; result=$?
    case $result in
      0) IN_A_ROW=0 ;;
      2) IN_A_ROW=$((IN_A_ROW + 1)); trouble=1
         sed -n "${job#*:}p" "$TMP/puts" >> "$TMP/retry" ;;
      *) IN_A_ROW=$((IN_A_ROW + 1)); FAILED=1 ;;
    esac
  done
  JOBS=''; RUNNING=0
  # On a connection that can't cope, carry on with fewer uploads at a time.
  if [ -n "$trouble" ] && [ "$PARALLEL" -gt 1 ]; then PARALLEL=$((PARALLEL / 2)); return 0; fi
  if [ "$IN_A_ROW" -ge "$STOP_AFTER" ]; then
    [ -z "$trouble" ] || no_connection
    die "$IN_A_ROW uploads in a row failed, so the rest were not tried and nothing was published. $AGAIN"
  fi
}

send_all() {
  FAILED=0; IN_A_ROW=0; JOBS=''; RUNNING=0; LAST_TRY=''; line=0
  : > "$TMP/retry"
  while IFS="$TAB" read -r kind file key type cache policy signature <&3; do
    line=$((line + 1))
    # Send only files from our own list, whatever the server asks for.
    if ! safe_path "$file" || ! grep -Fxq -- "$file" "$TMP/names"; then
      say "FAIL $file (not one of the files offered for upload, so not sent)"; FAILED=1; continue
    fi
    send_file "$file" "$key" "$type" "$cache" "$policy" "$signature" &
    JOBS="$JOBS $!:$line"; RUNNING=$((RUNNING + 1))
    [ "$RUNNING" -lt "$PARALLEL" ] || wait_group
  done 3< "$TMP/puts"
  wait_group

  [ -s "$TMP/retry" ] || return 0
  echo "Retrying $(wc -l < "$TMP/retry" | tr -d ' ') upload(s) that hit a connection problem, one at a time..."
  LAST_TRY=1; IN_A_ROW=0
  while IFS="$TAB" read -r kind file key type cache policy signature <&3; do
    if send_file "$file" "$key" "$type" "$cache" "$policy" "$signature"; then
      IN_A_ROW=0
    else
      FAILED=1; IN_A_ROW=$((IN_A_ROW + 1))
      if [ "$IN_A_ROW" -ge 3 ]; then
        no_connection
        die "3 retries in a row failed, so the rest were not tried and nothing was published. $AGAIN"
      fi
    fi
  done 3< "$TMP/retry"
}

upload_and_publish() {
  AGAIN="Run this same command again (or call the tool again for a new code if this one has expired): files already uploaded are skipped."
  echo "Comparing $(wc -l < "$TMP/names" | tr -d ' ') file(s) with the website..."
  get_plan list "$TMP/list"
  read_plan
  grep "^PUT$TAB" "$TMP/plan" > "$TMP/puts"
  [ -s "$TMP/puts" ] || finish

  send_all
  [ "$FAILED" = 0 ] || die "some uploads failed (see above), so nothing was published. $AGAIN"
  if [ "$PUBLISH" = yes ]; then
    if ask publish; then say "$(cat "$TMP/answer")"
    elif [ "$STATUS" = 403 ]; then exit 1   # the account can't publish now, already explained
    else die "the files are uploaded but NOT live yet. Calling publish() makes them live."; fi
  fi
  finish
}

# --- Downloading -----------------------------------------------------------

# get_file PATH ADDRESS MD5 ORIGINAL_MD5
get_file() {
  dest="$ROOT/$1"
  if through_link "$1"; then say "FAIL $1 (its folder is a link, so not written)"; return 1; fi
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    have=$(md5_of "$dest" 2>/dev/null)
    if [ "$have" = "$3" ] || [ "$have" = "$4" ]; then SAME=$((SAME + 1)); return 0; fi
    if [ -z "$REPLACE" ]; then
      say "CHANGED $1 (differs from the website's version; local file left as is)"
      CHANGED=$((CHANGED + 1)); return 0
    fi
    if [ -d "$dest" ]; then say "FAIL $1 (there is a local folder with that name)"; return 1; fi
  fi
  mkdir -p "$(dirname "$dest")" || { say "FAIL $1 (could not create its folder)"; return 1; }
  http=$(curl -gsS --connect-timeout 10 --speed-limit 1024 --speed-time 30 -m 600 \
    -o "$TMP/file" -w '%{http_code}' "$FILES$2" 2>/dev/null)
  [ "$http" = 200 ] || { say "FAIL $1 (HTTP ${http:-000})"; [ "${http:-000}" != 000 ] || OFFLINE=$((OFFLINE + 1)); return 1; }
  OFFLINE=0
  # Checked before it replaces anything, so a broken download never does.
  [ "$(md5_of "$TMP/file")" = "$3" ] || { say "FAIL $1 (checksum mismatch after download)"; return 1; }
  if cp "$TMP/file" "$dest.ikumihost-part" && mv -f "$dest.ikumihost-part" "$dest"; then say "OK   $1"
  else rm -f "$dest.ikumihost-part"; say "FAIL $1 (could not write the file)"; return 1; fi
}

download_all() {
  get_plan files
  read_plan
  FAILED=0; SAME=0; CHANGED=0; OFFLINE=0
  while IFS="$TAB" read -r kind file address md5 original rest <&3; do
    [ "$kind" = GET ] || continue
    if ! safe_path "$file"; then say "FAIL $file (path not allowed)"; FAILED=1; continue; fi
    get_file "$file" "$address" "$md5" "$original" || FAILED=1
    if [ "$OFFLINE" -ge 3 ]; then no_connection; die "3 downloads in a row failed, so the rest were not tried."; fi
  done 3< "$TMP/plan"
  [ "$SAME" = 0 ] || echo "$SAME file(s) already identical locally, left as is."
  [ "$CHANGED" = 0 ] || echo "$CHANGED file(s) marked CHANGED differ between the website and this folder and were NOT overwritten. Ask the user which version to keep. With --replace at the end of the command, the website's version replaces every one of them."
  [ "$FAILED" = 0 ] || die "some files were not downloaded (see above). Run this same command again: files already downloaded are skipped."
  finish
}

# --- Start -----------------------------------------------------------------

[ $# -ge 3 ] || { sed -n '4,9p' "$0" | cut -c3-; exit 2; }
ACTION=$1; CODE=$2; ROOT=$3; shift 3

case "$CODE" in *[!A-Za-z0-9_-]*|'') die "that is not a valid transfer code." ;; esac
command -v curl >/dev/null 2>&1 || die "curl is not available here."
[ "$ACTION" != download ] || mkdir -p "$ROOT" || die "could not create the folder: $ROOT"
[ -d "$ROOT" ] || die "website folder not found: $ROOT"
ROOT=$(cd "$ROOT" && pwd -P) || die "could not open the folder."

TMP=$(mktemp -d) || die "could not create a temporary folder."
trap 'rm -rf "$TMP"' EXIT
trap 'exit 130' INT TERM
: > "$TMP/list"; : > "$TMP/names"

case "$ACTION" in
  sync)
    SUB=${1:-}; SUB=${SUB%/}
    if [ -n "$SUB" ]; then
      safe_path "$SUB" || die "the subfolder must be a path inside the website folder, like images."
      [ -d "$ROOT/$SUB" ] || die "subfolder not found: $ROOT/$SUB"
      ! through_link "$SUB/x" || die "the subfolder is a link to somewhere else: $SUB"
      printf 'FOLDER %s\n' "$SUB" > "$TMP/list"
    fi
    (cd "$ROOT" && find "./$SUB" -type f) | sed 's|^\./||; s|^/||' > "$TMP/found"
    while IFS= read -r file <&3; do
      if safe_path "$file" && ! hidden "$file"; then list_file "$file"; fi
    done 3< "$TMP/found"
    [ -s "$TMP/names" ] || die "no files found in $ROOT/$SUB"
    upload_and_publish ;;
  upload)
    [ $# -gt 0 ] || die "name at least one file to upload."
    for file in "$@"; do
      file=${file#./}
      safe_path "$file" || die "use paths inside the website folder, like images/photo.jpg: $file"
      ! hidden "$file" || die "hidden files are never uploaded: $file"
      [ -f "$ROOT/$file" ] || die "file not found: $ROOT/$file"
      if [ -L "$ROOT/$file" ] || through_link "$file"; then die "this is a link to somewhere else, so it is not uploaded: $file"; fi
      list_file "$file"
    done
    upload_and_publish ;;
  download)
    REPLACE=''
    case "${1:-}" in
      '') ;;
      --replace) REPLACE=1 ;;
      *) die "unknown option: $1 (only --replace)" ;;
    esac
    download_all ;;
  *) die "unknown action: $ACTION (use sync, upload or download)" ;;
esac
