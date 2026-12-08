#!/usr/bin/env bash
# Makes the secrets of the production profile of deploy/compose.yaml in ./secrets (specification section 7, Appendix
# E.2 and E.3; decisions D-66 to D-68, D-72, D-82). The worked example of compose/make-secrets.sh, for an operator:
# one deployment certificate, the store's keystore and password, the users file, the client certificates the process
# trusts and the providers file. Your own certificate instead: README.md says what the files are.
#
#   ./make-secrets.sh --user operator --client tools
#   ./make-secrets.sh --host rig-a.example.com --user operator --user driller --client tools --provider SmartConnect=operator
#
#   --host NAME               a name the machine is reached by, in the certificate (default: DWIS_HOST of .env, or localhost);
#                             the container names, localhost and 127.0.0.1 are always in it
#   --user NAME               a user of the real-time process (user name and password token); repeatable; default: operator.
#                             The password is random, written to secrets/NAME-password; --password-file FILE gives the
#                             next --user's password instead (the first line of the file)
#   --client NAME             a client application certificate the process trusts, a PEM pair in secrets/clients/ with the
#                             application URI urn:d-wis:blackboard:NAME; repeatable; none by default. tools is what the
#                             conformance suite of this repository presents
#   --provider NAME[=USER,…]  a provider of the providers file, bound to the listed users (default: every --user);
#                             repeatable; without one the file binds nothing and the README says what that means
#   --force                   replace an existing secrets folder (it is kept otherwise, and the script stops)
#
# Needs openssl and docker (the users file is hashed by the real-time image, REALTIME_TAG or DWIS_VERSION of .env).
set -euo pipefail
export MSYS_NO_PATHCONV=1 # Git Bash on Windows turns "/CN=..." into a Windows path unless told not to; harmless elsewhere
cd "$(dirname "$0")"

if [ -f .env ]; then set -a; . ./.env; set +a; fi
host="${DWIS_HOST:-localhost}"
users=()
password_files=()
next_password_file=""
clients=()
providers=()
force=false
while [ $# -gt 0 ]; do
  case "$1" in
    --host) host="$2"; shift 2 ;;
    --user) users+=("$2"); password_files+=("$next_password_file"); next_password_file=""; shift 2 ;;
    --password-file) next_password_file="$2"; shift 2 ;;
    --client) clients+=("$2"); shift 2 ;;
    --provider) providers+=("$2"); shift 2 ;;
    --force) force=true; shift ;;
    *) echo "unknown option: $1 (see the comment at the top of this script)"; exit 2 ;;
  esac
done
[ "${#users[@]}" -gt 0 ] || { users=(operator); password_files=(""); }
realtime_image="digiwells/dwis.blackboard.realtime:${REALTIME_TAG:-${DWIS_VERSION:-edge}}"

secrets="$PWD/secrets"
if [ -e "$secrets" ] && ! $force; then
  echo "$secrets exists; --force replaces it (the users, passwords and certificates in it are lost)"
  exit 1
fi
rm -rf "$secrets"
mkdir -p "$secrets/fuseki" "$secrets/trusted" "$secrets/clients"
cd "$secrets"

random() { openssl rand -hex 12; }

# The deployment certificate (E.2, D-68): one year, every name the containers are reached by, the host's name, and the
# application URI of the real-time process. The four key usages are what the OPC UA stack demands of an application
# certificate; TLS is content with them too.
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=DWIS Blackboard ${host}/O=D-WIS" \
  -addext "subjectAltName=DNS:realtime,DNS:semantic,DNS:fuseki,DNS:localhost,DNS:${host},IP:127.0.0.1,URI:urn:d-wis:blackboard:realtime" \
  -addext "keyUsage=critical,digitalSignature,nonRepudiation,keyEncipherment,dataEncipherment" -addext "extendedKeyUsage=serverAuth,clientAuth" \
  -keyout deployment.key -out deployment.crt 2> /dev/null

# Fuseki: the keystore of the deployment certificate and the password file (user: password); the semantic service and
# the loader read the same password from store-password.
keystore_password="$(random)"
openssl pkcs12 -export -in deployment.crt -inkey deployment.key -out fuseki/keystore.p12 -passout "pass:${keystore_password}"
printf '{ "keystore": "/secrets/keystore.p12", "passwd": "%s" }\n' "$keystore_password" > fuseki/https.json
store_password="$(random)"
printf 'dwis-semantic: %s\n' "$store_password" > fuseki/passwd
printf '%s\n' "$store_password" > store-password

# The users file of the real-time process (D-67), hashed by the real-time image's own hash-password command (the
# password on standard input): the first user makes the file, the others are added to it through a bind mount (the
# container runs as its own user, so the file is made writable for the add and closed again below).
secrets_host="$(pwd -W 2> /dev/null || pwd)" # the Windows form of the folder for Docker Desktop, the plain one elsewhere
for i in "${!users[@]}"; do
  user="${users[$i]}"
  if [ -n "${password_files[$i]}" ]; then
    password="$(head -n 1 "${password_files[$i]}")"
  else
    password="$(random)"
    printf '%s\n' "$password" > "${user}-password"
  fi
  if [ "$i" -eq 0 ]; then
    printf '%s\n' "$password" | docker run --rm -i "$realtime_image" hash-password "$user" > users.json
    chmod 666 users.json
  else
    printf '%s\n' "$password" | docker run --rm -i -v "${secrets_host}:/secrets" "$realtime_image" hash-password "$user" --file /secrets/users.json
  fi
done

# The client certificates the process trusts (E.3: nothing accepted on trust): a PEM pair the application presents,
# with its application URI, and its DER form in the trusted folder the process mounts.
for client in "${clients[@]}"; do
  openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=DWIS Blackboard client ${client}/O=D-WIS" \
    -addext "subjectAltName=DNS:localhost,URI:urn:d-wis:blackboard:${client}" \
    -addext "keyUsage=critical,digitalSignature,nonRepudiation,keyEncipherment,dataEncipherment" -addext "extendedKeyUsage=serverAuth,clientAuth" \
    -keyout "clients/${client}.key" -out "clients/${client}.crt" 2> /dev/null
  openssl x509 -in "clients/${client}.crt" -outform der -out "trusted/${client}.der"
done

# The providers file of both processes (T-SEC-3, D-82): a provider in it may be changed only by an identity it lists
# (the user name of the session, or the client certificate's common name on the HTTP API), one not in it by nobody.
all_users="$(printf '"%s", ' "${users[@]}")"
all_users="${all_users%, }"
{
  printf '{ "providers": ['
  first=true
  seen=" "
  for entry in "${providers[@]}"; do
    name="${entry%%=*}"
    case "$seen" in *" $name "*) echo "make-secrets: --provider $name given twice, the first one counts" >&2; continue ;; esac
    seen="$seen$name "
    if [ "$entry" = "$name" ]; then
      identities="$all_users"
    else
      identities="$(printf '%s' "${entry#*=}" | sed 's/,/", "/g; s/^/"/; s/$/"/')"
    fi
    if $first; then first=false; else printf ','; fi
    printf '\n  { "name": "%s", "identities": [ %s ] }' "$name" "$identities"
  done
  if ! $first; then printf '\n'; fi
  printf '] }\n'
} > providers.json

# The containers run as their own users (app 1654, fuseki 1000) and read the files, the keys included, through bind
# mounts: the folder itself is what to keep to the operator (the README says so).
chmod 644 ./*.crt ./*.key ./*.json ./*-password fuseki/* trusted/* 2> /dev/null || true
chmod 644 clients/* 2> /dev/null || true
echo "secrets made in $secrets: certificate for ${host}, users ${users[*]}, clients ${clients[*]:-none}, $(grep -c '"name"' providers.json || true) providers bound"
[ "${#providers[@]}" -gt 0 ] || echo "no provider bound: the production profile lets nobody inject or write until providers.json names the providers (README.md)"
