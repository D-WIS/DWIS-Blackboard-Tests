# Image digiwells/dwis.blackboard.conformance (M6.7, Tests #55; R-MOD-3, Appendix H.5): the conformance suite as a
# container, so that anyone runs it against a Blackboard endpoint without a checkout or a .NET SDK.
# Build from the repository root (the .dockerignore there keeps the context to the tool's sources):
#   docker build -f tools/conformance/Dockerfile -t digiwells/dwis.blackboard.conformance:dev .
# The release workflow passes the tag's version (--build-arg VERSION=1.0.0-alpha.1), so the assembly carries it.
# Run (tools/conformance/README.md says more):
#   docker run --rm digiwells/dwis.blackboard.conformance:edge --endpoint opc.tcp://host:48030

FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
ARG VERSION=1.0.0-dev
WORKDIR /source
COPY global.json ./
COPY tools/consumer/config/ tools/consumer/config/
COPY tools/conformance/ tools/conformance/
RUN dotnet publish tools/conformance/DWIS.Blackboard.Conformance.csproj -c Release -o /app -p:Version=${VERSION}

# The plain runtime image, not the ASP.NET one: the suite is an OPC UA client. It keeps ICU: the OPC Foundation
# stack builds its resource texts with named cultures and fails to start in invariant mode.
FROM mcr.microsoft.com/dotnet/runtime:10.0 AS runtime
# The base image's Ubuntu packages brought up to date at build time, so that a fix Ubuntu published after the base
# image was made is in: the scan (Trivy, CRITICAL and HIGH with a fix) blocks the merge and the release otherwise, as
# it did on 9 and 10 December 2026 with CVE-2026-136270 in glibc (note 110 of the design repository).
RUN apt-get update && apt-get upgrade -y --no-install-recommends && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=build /app .
# Where a run mounts what it brings: a folder of manifests (--manifests /manifests), the credentials of a production
# endpoint (--certificate /secrets/… and the rest), and the folder the reports are written to (--report-json
# /reports/report.json). The suite's own small manifest is in the assembly; it needs no mount. The suite runs as the
# image's unprivileged user and keeps its OPC UA certificate under /tmp; a bind-mounted reports folder must be
# writable by that user, or the run passes --user "$(id -u):$(id -g)" so that the suite runs as the caller.
RUN mkdir -p /manifests /secrets /reports && chown app:app /reports
USER app
ENTRYPOINT ["dotnet", "DWIS.Blackboard.Conformance.dll"]
CMD ["--help"]
