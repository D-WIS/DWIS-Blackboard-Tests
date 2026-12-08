#!/usr/bin/env bash
# The conformance suite against the running stack (T-MOD-1; M4.5, M5.9, M6.7): from its image when CONFORMANCE_IMAGE
# names one (the milestone 6 demo, the suite run from its image against the stack), else from the build of this
# checkout (tools/conformance/bin/Release/net10.0), else skipped with a line. Run from the repository root or from
# anywhere: the script moves there.
#   ./compose/conformance.sh               the lab stack of compose/compose.yaml: no security, anonymous, the
#                                          manifest library of fixtures/manifests/library; the reports in
#                                          TestResults/conformance/report.{json,txt}
#   ./compose/conformance.sh --production  the production stack of production.sh: the tools' certificate and the user
#                                          "conformance" over SignAndEncrypt, "other" as the second user for C-13;
#                                          the reports in TestResults/production/conformance.{json,txt}
#   CONFORMANCE_IMAGE=digiwells/dwis.blackboard.conformance:ci ./compose/conformance.sh
# From the image, the container joins the stack's network (dwis-blackboard_default) and reaches the process as
# opc.tcp://realtime:48030 (the deployment certificate of the production profile names that host); the library,
# the secrets and the reports folder are bind mounts, and the suite runs as this user so that it can write the
# reports on Linux (Docker Desktop lets any user write a bind mount, so --user does no harm there).
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

production=false
for arg in "$@"; do
  case "$arg" in
    --production) production=true ;;
    *) echo "unknown option: $arg"; exit 2 ;;
  esac
done

if $production; then
  reports=TestResults/production
  json=conformance.json
  text=conformance.txt
else
  reports=TestResults/conformance
  json=report.json
  text=report.txt
fi
mkdir -p "$reports"
root="$(pwd -W 2> /dev/null || pwd)" # the Windows form of the folder for Docker Desktop, the plain one elsewhere

if [ -n "${CONFORMANCE_IMAGE:-}" ]; then
  echo "the conformance suite from the image $CONFORMANCE_IMAGE against the $($production && echo production || echo lab) stack"
  args=(--endpoint opc.tcp://realtime:48030 --manifests /manifests --report-json "/reports/$json" --report "/reports/$text")
  mounts=(-v "$root/fixtures/manifests/library:/manifests:ro" -v "$root/$reports:/reports")
  if $production; then
    args+=(--certificate /secrets/tools.crt --key /secrets/tools.key --trust /secrets/deployment.crt
      --user conformance --password-file /secrets/conformance-password
      --second-user other --second-password-file /secrets/other-password)
    mounts+=(-v "$root/compose/secrets:/secrets:ro")
  fi
  docker run --rm --network dwis-blackboard_default --user "$(id -u):$(id -g)" "${mounts[@]}" "$CONFORMANCE_IMAGE" "${args[@]}"
  exit 0
fi

suite=tools/conformance/bin/Release/net10.0/DWIS.Blackboard.Conformance.dll
if [ ! -f "$suite" ]; then
  echo "the conformance suite skipped: $suite is not built (dotnet build DWIS.Blackboard.Tests.slnx -c Release) and CONFORMANCE_IMAGE names no image"
  exit 0
fi
echo "the conformance suite from the build against the $($production && echo production || echo lab) stack"
args=(--endpoint opc.tcp://127.0.0.1:48030 --manifests fixtures/manifests/library --report-json "$reports/$json" --report "$reports/$text")
if $production; then
  args+=(--certificate compose/secrets/tools.crt --key compose/secrets/tools.key --trust compose/secrets/deployment.crt
    --user conformance --password-file compose/secrets/conformance-password
    --second-user other --second-password-file compose/secrets/other-password)
fi
dotnet "$suite" "${args[@]}"
