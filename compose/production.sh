#!/usr/bin/env bash
# The production profile of the stack and the security checks of Appendix E.5 (M5.9, Tests #36; test plan T-SEC-1 to
# T-SEC-5): makes the secrets, starts the stack with production.yaml over compose.yaml, waits for the vocabulary and
# the services, then checks from a curl container on the stack's network (nothing but the OPC UA port is published):
#   T-SEC-2  the HTTP API and the gRPC service refuse a client without the certificate and serve the deployment one;
#            Fuseki refuses a client without the password and serves the one with it, over HTTPS;
#   T-SEC-4  the SPARQL endpoint of the API cuts a query at the row limit (DWIS-Truncated) and at the time limit (504);
#   T-SEC-5  no "LAB PROFILE" line in the logs of the production profile (the lab's line is checked by smoke.sh);
# then from this machine, when the solution is built:
#   T-SEC-1  the security tests of the compatibility project over the wire (no None endpoint, anonymous and a wrong
#            password refused, a stranger's certificate refused, the listed user accepted),
#   T-SEC-3  the same class (M6.6, D-82): the user "other" may not inject, update, delete or write ProviderA's
#            manifest, bound to "conformance" in the providers file; "conformance" may; each changes its own
#            provider and not the other's; a provider not in the file is changed by nobody; and
#   T-MOD-1  the conformance suite with the tools' certificate and the user "conformance" over SignAndEncrypt, with
#            "other" as its second user for C-13 (provider isolation).
# Used by CI after the lab suites, and by hand.
#   ./production.sh              keep the stack running afterwards
#   ./production.sh --down       stop it and remove the volumes at the end
#   ./production.sh --no-build   use the images at hand (the default in CI; the real-time image makes the users file)
# Needs curl, openssl and docker; dotnet for the tests and the suite (skipped with a line when they are not built).
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")"

down=false
build=true
for arg in "$@"; do
  case "$arg" in
    --down) down=true ;;
    --no-build) build=false ;;
    *) echo "unknown option: $arg"; exit 2 ;;
  esac
done

compose_dir="$(pwd -W 2> /dev/null || pwd)" # the Windows form of the folder for Docker Desktop, the plain one elsewhere
compose() { docker compose -f "$compose_dir/compose.yaml" -f "$compose_dir/production.yaml" "$@"; }
secrets_host="$(cd secrets 2> /dev/null && (pwd -W 2> /dev/null || pwd) || true)"
# curl on the stack's network with the secrets at /secrets; the exit code is curl's.
incurl() { docker run --rm --network dwis-blackboard_default -v "${secrets_host}:/secrets:ro" curlimages/curl:8.23.0 -s "$@"; }
# The same with the deployment certificate as the client's and trusted as the server's.
ascert() { incurl --cert /secrets/deployment.crt --key /secrets/deployment.key --cacert /secrets/deployment.crt "$@"; }

logs_on_failure() {
  echo "--- semantic"; compose logs --no-log-prefix semantic | tail -60
  echo "--- realtime"; compose logs --no-log-prefix realtime | tail -60
  echo "--- fuseki"; compose logs --no-log-prefix fuseki | tail -30
}
trap 'status=$?; if [ $status -ne 0 ]; then logs_on_failure; fi; if $down; then compose down -v; fi; exit $status' EXIT

# A clean start: the lab stack's volumes hold a lab certificate and a store without the password.
compose down -v > /dev/null 2>&1 || true
./make-secrets.sh
secrets_host="$(cd secrets && (pwd -W 2> /dev/null || pwd))"
if $build; then compose up -d; else compose up -d --no-build; fi

echo "checking the vocabulary loader"
status="$(docker inspect -f '{{.State.ExitCode}}' "$(compose ps -aq vocabulary)")"
compose logs --no-log-prefix vocabulary | tail -5
[ "$status" -eq 0 ] || { echo "vocabulary loader failed with $status"; exit 1; }

echo "waiting for the semantic service (over TLS, with the deployment certificate)"
i=0
until [ "$(ascert -o /dev/null -w '%{http_code}' https://semantic:8080/api/v1/health)" = "200" ]; do
  i=$((i + 1))
  [ "$i" -lt 45 ] || { echo "the semantic service did not become healthy in time"; ascert https://semantic:8080/api/v1/health || true; exit 1; }
  sleep 2
done
echo "waiting for the real-time process (its log says when it serves; the published port answers before that, it is Docker's)"
# The greps on the logs read to the end: under pipefail a grep -q that stops at the first match makes docker compose logs fail on the closed pipe (seen in CI).
i=0
until compose logs --no-log-prefix realtime 2> /dev/null | grep "with the production profile" > /dev/null; do
  i=$((i + 1))
  [ "$i" -lt 60 ] || { echo "the real-time process did not start with the production profile in time"; exit 1; }
  sleep 2
done

echo "T-SEC-2: the HTTP API, the gRPC service and the store refuse a client without the certificate or the password"
if incurl --cacert /secrets/deployment.crt -o /dev/null https://semantic:8080/api/v1/health; then echo "the HTTP API served a client without a certificate"; exit 1; fi
if incurl --cacert /secrets/deployment.crt --http2-prior-knowledge -o /dev/null https://semantic:8081/; then echo "the gRPC service served a client without a certificate"; exit 1; fi
code="$(ascert --http2-prior-knowledge -o /dev/null -w '%{http_code}' https://semantic:8081/)"
[ "$code" != "000" ] || { echo "the gRPC service did not answer the deployment certificate"; exit 1; }
code="$(incurl --cacert /secrets/deployment.crt -o /dev/null -w '%{http_code}' 'https://fuseki:3043/$/ping')"
[ "$code" = "401" ] || { echo "Fuseki answered $code to a client without the password, not 401"; exit 1; }
code="$(incurl --cacert /secrets/deployment.crt -o /dev/null -w '%{http_code}' 'http://fuseki:3030/$/ping')"
[ "$code" = "401" ] || { echo "Fuseki's plain port answered $code to a client without the password, not 401"; exit 1; }
if incurl --cacert /secrets/deployment.crt -X POST --data-urlencode 'update=INSERT DATA { <urn:x> <urn:y> <urn:z> }' -o /dev/null --fail 'https://fuseki:3043/dwis/update'; then echo "Fuseki took an update without the password"; exit 1; fi
code="$(incurl --cacert /secrets/deployment.crt -u "dwis-semantic:$(cat secrets/store-password)" -o /dev/null -w '%{http_code}' 'https://fuseki:3043/$/ping')"
[ "$code" = "200" ] || { echo "Fuseki answered $code to the store user over HTTPS, not 200"; exit 1; }
if incurl -o /dev/null 'https://fuseki:3043/$/ping'; then echo "Fuseki's certificate was accepted without trust"; exit 1; fi
echo "T-SEC-2 passed"

echo "T-SEC-4: the row limit and the time limit of the SPARQL endpoint"
headers="$(ascert -D - -o /dev/null -G https://semantic:8080/api/v1/sparql --data-urlencode 'query=SELECT ?s ?p ?o WHERE { ?s ?p ?o } LIMIT 20000')"
printf '%s' "$headers" | grep -qi '^DWIS-Truncated: true' || { echo "no DWIS-Truncated header on a query past the row limit"; printf '%s\n' "$headers"; exit 1; }
vocabulary="$(ascert https://semantic:8080/api/v1/vocabulary | grep -o '"graph":"[^"]*"' | head -1 | sed 's/"graph":"//; s/"$//')"
[ -n "$vocabulary" ] || { echo "the vocabulary graph is not in the vocabulary report"; exit 1; }
code="$(ascert --max-time 120 -o /tmp/timeout.json -w '%{http_code}' -G https://semantic:8080/api/v1/sparql --data-urlencode "query=SELECT (COUNT(*) AS ?n) WHERE { GRAPH <${vocabulary}> { ?a ?b ?c . ?d ?e ?f . ?g ?h ?i . ?j ?k ?l } }")"
[ "$code" = "504" ] || { echo "a query past the time limit answered $code, not 504"; exit 1; }
echo "T-SEC-4 passed"

echo "T-SEC-5: no lab announcement in the production logs"
if compose logs --no-log-prefix semantic realtime | grep "LAB PROFILE" > /dev/null; then echo "a LAB PROFILE line in the production logs"; exit 1; fi
compose logs --no-log-prefix semantic | grep "Production profile" > /dev/null || { echo "the semantic service did not announce the production profile"; exit 1; }
compose logs --no-log-prefix realtime | grep "with the production profile" > /dev/null || { echo "the real-time process did not announce the production profile"; exit 1; }
echo "T-SEC-5 passed"

cd ..
tests=tests/DWIS.Blackboard.Compatibility.Tests/bin/Release/net10.0/DWIS.Blackboard.Compatibility.Tests.dll
if [ -f "$tests" ]; then
  echo "T-SEC-1 and T-SEC-3: the security tests over the wire"
  # The secrets folder as an absolute path in the platform's own form: the xUnit runner runs the tests from the assembly's folder.
  DWIS_REALTIME_ENDPOINT=opc.tcp://127.0.0.1:48030 DWIS_SECRETS="$secrets_host" \
    dotnet "$tests" -class DWIS.Blackboard.Compatibility.Tests.SecurityTests -result-trx TestResults/production/security.trx
else
  echo "T-SEC-1 skipped: $tests is not built (dotnet build DWIS.Blackboard.Tests.slnx -c Release)"
fi
suite=tools/conformance/bin/Release/net10.0/DWIS.Blackboard.Conformance.dll
if [ -f "$suite" ]; then
  echo "the conformance suite with credentials over SignAndEncrypt (T-MOD-1 in production, C-13 with the second user)"
  dotnet "$suite" --endpoint opc.tcp://127.0.0.1:48030 --manifests fixtures/manifests/library \
    --certificate compose/secrets/tools.crt --key compose/secrets/tools.key --trust compose/secrets/deployment.crt \
    --user conformance --password-file compose/secrets/conformance-password \
    --second-user other --second-password-file compose/secrets/other-password \
    --report-json TestResults/production/conformance.json --report TestResults/production/conformance.txt
else
  echo "the conformance suite skipped: $suite is not built"
fi
echo "production profile checks passed"
