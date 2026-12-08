# The conformance suite

A tool that checks any Blackboard endpoint for the behaviour the clients depend on (specification R-MOD-3, Appendix H.5 of the design repository): the `DDHubServer` object and its nine methods as the old server declares them, `Inject`, `Update` and `Delete` with their answers, the variables with their validity booleans, `ResolveQuery` and the registered queries with their diffs on an inject and on a remove, `GetResources`, the refusals, and, with a second user, the provider isolation of the production profile. One line per check, `PASS`, `FAIL` with the reason or `SKIP` with the reason; a JSON report when asked; exit code 0 when every check passed, 1 otherwise, 2 for a usage error.

**Blackboard API 2 compatible** means: every check passes. The suite is the definition of the term; an implementation that passes it, with the credentials and the second user given so that no check is skipped, may call itself compatible (Appendix H.5). The Rig Edition passes it on every merge (T-MOD-1), on the lab profile and on the production profile.

## Run from the image

The image `digiwells/dwis.blackboard.conformance` (tags as in the repository README: `edge`, `sha-<commit>`, a version) holds the suite and its own small manifest; nothing else is needed for a lab endpoint:

```bash
docker run --rm digiwells/dwis.blackboard.conformance:edge --endpoint opc.tcp://host.docker.internal:48030
```

`host.docker.internal` is this machine from inside a container (Docker Desktop; on Linux add `--add-host host.docker.internal:host-gateway`); a process on the same Docker network is reached by its container name (`--network <network> … --endpoint opc.tcp://realtime:48030`).

More manifests, a folder with one folder per manifest holding `manifest.json` (as `fixtures/manifests/library` of this repository), and the reports, written to a mounted folder:

```bash
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD/fixtures/manifests/library:/manifests:ro" -v "$PWD/reports:/reports" \
  digiwells/dwis.blackboard.conformance:edge --endpoint opc.tcp://host.docker.internal:48030 \
  --manifests /manifests --report-json /reports/report.json --report /reports/report.txt
```

`--user` makes the suite run as you, so that it can write the mounted reports folder on Linux (the image's own user cannot write a folder you own); Docker Desktop needs no such thing. A production endpoint (specification section 7) takes the credentials from a mounted folder:

```bash
docker run --rm -v "$PWD/secrets:/secrets:ro" \
  digiwells/dwis.blackboard.conformance:edge --endpoint opc.tcp://host.docker.internal:48030 \
  --certificate /secrets/clients/tools.crt --key /secrets/clients/tools.key --trust /secrets/deployment.crt \
  --user operator --password-file /secrets/operator-password \
  --second-user guest --second-password-file /secrets/guest-password
```

`--certificate` and `--key` are the suite's own application certificate as a PEM pair, which the endpoint must trust (the Rig Edition: the DER form in its trusted store, `deploy/make-secrets.sh --client tools`); `--trust` the certificate the suite accepts as the server's; `--user` and `--password-file` a user of the endpoint, bound to the provider `Conformance` and to the providers of every manifest given (the Rig Edition: its providers file); `--second-user` and `--second-password-file` a user bound to none of them, for C-13. The suite then connects over the best `SignAndEncrypt` endpoint. Without credentials it connects without security and anonymously, as a lab endpoint allows, and C-13 is a `SKIP` line.

## Run from a checkout

`dotnet run --project tools/conformance -- --endpoint opc.tcp://host:48030 [--manifests DIR] [--manifest FILE]... [--report-json FILE] [--report FILE] [--certificate FILE --key FILE --trust FILE --user NAME --password-file FILE] [--second-user NAME --second-password-file FILE]`; `compose/conformance.sh` runs it against the stack of this repository, from the image named by `CONFORMANCE_IMAGE` or from the build.

## The checks

| Check | What |
| --- | --- |
| C-01 | the `DDHubServer` object is under `Objects`, found by browse name |
| C-02 | its nine methods are its children, declared as the old server declares them |
| C-03 | `Inject` of each manifest answers a `ManifestInjectionResult` with every provided variable mapped, or `BadInvalidArgument` when the service refuses the manifest |
| C-04 | every provided variable of an injected manifest exists with its `_validitySignal` boolean |
| C-05 | `ResolveQuery` answers the `QueryResult` shape, `http://ddhub.no/` namespaces, the old server's column names |
| C-06 | `RegisterQuery` answers the initial diff and a diff variable; once the suite's own manifest is injected, it carries a diff with the signal added |
| C-07 | `UnregisterQuery` answers true for the session's query |
| C-08 | `Register` and `Resolve` answer `BadNotSupported` |
| C-09 | `GetResources` answers the resource file shape |
| C-10 | a text that is not a manifest answers `BadInvalidArgument` |
| C-11 | under `DDHubServer` there are only objects, variables and methods |
| C-12 | `Delete` answers true for each injected manifest and its variables go |
| C-13 | with the second user: a user not bound to the suite's provider is refused `BadUserAccessDenied` on `Inject`, `Delete` and a write of the suite's variable, which keeps its value; a `SKIP` line without |
| C-14 | `Update` of the suite's own manifest, with a second variable and node added, answers a `ManifestInjectionResult` with both variables mapped, and the new variable exists with its validity boolean |
| C-15 | once the suite's own manifest is deleted, the registered query's diff variable carries a diff with the signal removed |

A manifest the semantic service itself fails on today (an `expected-report.json` next to it with a 5xx status) is skipped with a `SKIP` line. The JSON report lists every check with its id, name, outcome, reason and time; `tests/DWIS.Blackboard.Conformance.Tests` (T-MOD-7) runs the suite against deliberately broken endpoints and checks that the matching check fails.
