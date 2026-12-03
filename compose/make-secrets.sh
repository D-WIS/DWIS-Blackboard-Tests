#!/usr/bin/env bash
# Makes the secrets of the production profile of the stack (M5.9, Tests #36; specification section 7, Appendix E.2 and
# E.3, decision D-73) in compose/secrets/, which git ignores: test material, made again on every run of production.sh.
#
#   deployment.crt, deployment.key   the one certificate of the deployment (E.2, D-68): a self-signed PEM pair naming
#                                    the three containers (realtime, semantic, fuseki), localhost and 127.0.0.1, and
#                                    the application URI of the real-time process; mounted in the three containers.
#   fuseki/keystore.p12, https.json  the same certificate as the PKCS12 keystore Fuseki's --https reads, and the JSON
#                                    file naming it and its password.
#   fuseki/passwd                    Fuseki's --passwd file: the store user and its password.
#   store-password                   the same password alone, for the semantic service (Store:PasswordFile).
#   users.json                       the users file of the real-time process (D-67): the user "conformance", hashed by
#                                    the real-time image's own hash-password command.
#   conformance-password             that user's password, for the conformance suite and the security tests.
#   tools.crt, tools.key             the certificate the test tools present as their OPC UA application certificate,
#                                    with the application URI urn:d-wis:blackboard:tools; trusted by the process through
#   trusted/tools.der                the same certificate in DER form, mounted into the process's trusted store.
#
# Needs openssl and docker (hash-password runs in the real-time image, REALTIME_TAG, default edge).
set -euo pipefail
# Git Bash on Windows turns "/CN=..." into a Windows path unless told not to; harmless elsewhere.
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"
secrets="$PWD/secrets"
rm -rf "$secrets"
mkdir -p "$secrets/fuseki" "$secrets/trusted"
cd "$secrets"

random() { openssl rand -hex 12; }

# The deployment certificate: one year, as the install step would make it, every name the containers are reached by. The
# four key usages are what the OPC UA stack demands of an application certificate (it refuses the certificate otherwise:
# "Usage of RSA certificate is not allowed"); TLS is content with them too.
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=DWIS Blackboard test deployment/O=D-WIS" \
  -addext "subjectAltName=DNS:realtime,DNS:semantic,DNS:fuseki,DNS:localhost,IP:127.0.0.1,URI:urn:d-wis:blackboard:realtime" \
  -addext "keyUsage=critical,digitalSignature,nonRepudiation,keyEncipherment,dataEncipherment" -addext "extendedKeyUsage=serverAuth,clientAuth" \
  -keyout deployment.key -out deployment.crt 2> /dev/null

# The tools' certificate: its own application URI (the OPC UA stack checks that a client's URI is in its certificate).
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=DWIS Blackboard test tools/O=D-WIS" \
  -addext "subjectAltName=DNS:localhost,URI:urn:d-wis:blackboard:tools" \
  -addext "keyUsage=critical,digitalSignature,nonRepudiation,keyEncipherment,dataEncipherment" -addext "extendedKeyUsage=serverAuth,clientAuth" \
  -keyout tools.key -out tools.crt 2> /dev/null
openssl x509 -in tools.crt -outform der -out trusted/tools.der

# Fuseki: the keystore of the deployment certificate and the password file (user: password).
keystore_password="$(random)"
openssl pkcs12 -export -in deployment.crt -inkey deployment.key -out fuseki/keystore.p12 -passout "pass:${keystore_password}"
printf '{ "keystore": "/secrets/keystore.p12", "passwd": "%s" }\n' "$keystore_password" > fuseki/https.json
store_password="$(random)"
printf 'dwis-semantic: %s\n' "$store_password" > fuseki/passwd
printf '%s\n' "$store_password" > store-password

# The users file of the real-time process, hashed by the host itself (the password on standard input, D-67).
conformance_password="$(random)"
printf '%s\n' "$conformance_password" > conformance-password
printf '%s\n' "$conformance_password" | docker run --rm -i "digiwells/dwis.blackboard.realtime:${REALTIME_TAG:-edge}" hash-password conformance > users.json

# The containers run as their own users (app 1654, fuseki 1000) and read the files through bind mounts.
chmod 644 ./*.crt ./*.key ./*.json ./*-password fuseki/* trusted/*
echo "secrets made in $secrets"
