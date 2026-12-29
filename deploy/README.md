# DWIS Blackboard Rig Edition on one machine

The compose file users start from (decision D-83 of the [design repository](https://github.com/D-WIS/DWIS-Blackboard-Design), milestone 6): the whole Blackboard from the published images, in the production security profile, with your own secrets. Four containers: the store (Apache Jena Fuseki), the vocabulary loader (one shot), the semantic service and the real-time process (the OPC UA server the applications connect to, `opc.tcp://HOST:48030`). The test stack of `../compose/` is something else: it carries the bridge, the hub and a second Blackboard for the tests.

What you need: Docker with the compose plugin (Docker Desktop, or Docker Engine on Linux), `bash` and `openssl` for the secrets script (Git Bash or WSL on Windows). About 3 GB of RAM for the stack.

## 1. Get the folder and pick the version

From the first release after 1.0.0-alpha.1, download `dwis-blackboard-rig-VERSION.zip` from the [release page](https://github.com/D-WIS/DWIS-Blackboard-Tests/releases) and unpack it (decision D-95): it holds this folder with `DWIS_VERSION` already set, and it is the folder the release workflow started before it attached it. `package.sh VERSION` makes the same zip from a checkout.

For 1.0.0-alpha.1, or to follow `main`, clone the repository:

```bash
git clone --branch v1.0.0-alpha.1 --depth 1 https://github.com/D-WIS/DWIS-Blackboard-Tests
cd DWIS-Blackboard-Tests/deploy
```

`.env` holds the settings. `DWIS_VERSION` is the version of the four images: a release (`1.0.0-alpha.1`: the Contracts, Semantic, RealTime and Tests repositories are tagged together, so the four images of one version belong together) or `edge`, the last merge of every repository. `DWIS_HOST` is the name this machine is reached by: the real-time process announces `opc.tcp://DWIS_HOST:DWIS_PORT` as its endpoint and the certificate carries that name, so a client elsewhere connects with the same name. Leave `localhost` for a machine whose clients run on it. The hub settings are for section 6.

## 2. Make the secrets

```bash
./make-secrets.sh --user operator --client tools
```

makes `secrets/` (git ignores it):

| File | What it is |
|---|---|
| `deployment.crt`, `deployment.key` | the one certificate of the deployment (Appendix E.2): self-signed, one year, naming the three containers, `localhost`, `DWIS_HOST` and the application URI `urn:d-wis:blackboard:realtime`. The real-time process presents it on OPC UA, the semantic service on its two TLS ports, Fuseki on HTTPS. |
| `fuseki/keystore.p12`, `fuseki/https.json`, `fuseki/passwd` | the same certificate as the PKCS12 keystore Fuseki reads, the file naming it and its password, and Fuseki's password file (the user `dwis-semantic`). |
| `store-password` | the store user's password alone, for the semantic service and the loader. |
| `users.json` | the users of the real-time process (user name and password token), hashed by the real-time image's own `hash-password` command; one per `--user`. The passwords are random, written to `NAME-password`; `--password-file FILE` before a `--user` gives that user's password instead. |
| `clients/NAME.crt`, `clients/NAME.key`, `trusted/NAME.der` | a client application certificate per `--client`, with the application URI `urn:d-wis:blackboard:NAME`; its DER form is in the folder the real-time process trusts. Nothing else is accepted on trust: an application whose certificate is not in `trusted/` is refused, whatever its user name. |
| `providers.json` | who may change what (section 5). |

Your own certificate instead of the self-signed one: replace `deployment.crt` and `deployment.key` (PEM, the key unencrypted) with a certificate that names the three containers (`realtime`, `semantic`, `fuseki`), `localhost` and your host in its subject alternative names, carries the URI `urn:d-wis:blackboard:realtime`, and has the key usages digital signature, non-repudiation, key encipherment and data encipherment (the OPC UA stack refuses it otherwise); then make the keystore again (`openssl pkcs12 -export …` as the script does) and keep `fuseki/https.json` pointing at it. A certificate from your own authority lets the clients trust the authority instead of the one certificate.

The folder exists already? The script stops; `--force` replaces it, and everything in it (users, passwords, certificates) is lost.

## 3. Start

```bash
docker compose up -d
./wait.sh
```

`up` pulls the four images, starts the store, runs the loader (it loads the vocabulary, the shapes, their closure and the units into the store, checks them, and copies the validation policy for the semantic service; `docker compose logs vocabulary` shows its summary line), then starts the semantic service and the real-time process. `wait.sh` exits 0 once the real-time process logs `OPC UA server started … with the production profile`, which it does only after the semantic service answered. Without it: `docker compose ps` (the store `healthy`, the loader `exited (0)`, the two processes `running`) and `docker compose logs semantic realtime`.

A process that refuses to start says why in its log: a missing file, a certificate that does not name its host, a providers file that is not one. Fix the secrets and `docker compose up -d` again.

Nothing is published but the OPC UA endpoint (`DWIS_PORT`, 48030), on every interface of the machine. To keep it on the machine, write `"127.0.0.1:${DWIS_PORT:-48030}:${DWIS_PORT:-48030}"` in `compose.yaml`, or firewall the port. The HTTP API (8080) and the gRPC service (8081) of the semantic service and the store (3030, 3043) stay on the stack's network; a tool that needs them runs on that network (`docker run --network dwis-blackboard-rig_default …`).

## 4. Connect

An application connects to `opc.tcp://DWIS_HOST:DWIS_PORT` (48030 unless `.env` says otherwise) over the `SignAndEncrypt` endpoint with its own application certificate (trusted, section 2) and a user name and password from the users file, and finds the `DDHubServer` object by its browse name as on the old server. The unchanged C# client 2.2.56 connects anonymously without security and cannot: it needs the lab profile (section 7) until the client release with credentials.

The check that everything is in place is the conformance suite of this repository, from its image at the same version (M6.7; `tools/conformance/README.md` says more), on the deployment's own network so that the process is `realtime`:

```bash
docker run --rm --network dwis-blackboard-rig_default -v "$PWD/secrets:/secrets:ro" \
  digiwells/dwis.blackboard.conformance:${DWIS_VERSION:-edge} --endpoint opc.tcp://realtime:${DWIS_PORT:-48030} \
  --certificate /secrets/clients/tools.crt --key /secrets/clients/tools.key --trust /secrets/deployment.crt \
  --user operator --password-file /secrets/operator-password
```

It injects its own small manifest as `operator`, which the providers file must allow (`--provider Conformance=operator`, section 5). With `-v "$PWD/../fixtures/manifests/library:/manifests:ro"` and `--manifests /manifests` it injects the manifest library of this repository too, which needs `--provider` for each provider of the library (the test stack's `../compose/make-secrets.sh` is the example of a file that binds the whole library); with a second user bound to none of them (`--second-user NAME --second-password-file /secrets/NAME-password`) it checks the provider isolation as well (C-13). Every check `PASS` means a Blackboard API 2 compatible endpoint (Appendix H.5 of the design).

## 5. Users and providers

**Users.** A user of the real-time process is a line of `users.json`. Another user later:

```bash
printf '%s\n' 'the-password' | docker run --rm -i -v "$PWD/secrets:/secrets" digiwells/dwis.blackboard.realtime:1.0.0-alpha.1 hash-password NAME --file /secrets/users.json
docker compose restart realtime
```

(the folder must be writable by the container's user for that command: `chmod 666 secrets/users.json` before, `chmod 644` after). A client certificate user is a certificate in `trusted/` whose common name is the identity.

**Providers.** In the production profile, a provider's manifests may be injected, updated and deleted, and its variables written, only by the identities `providers.json` binds to it, and a provider the file does not name may be changed by nobody (decision D-82, specification section 7). The identity is the session's user name on OPC UA and the client certificate's common name on the HTTP API. The file:

```json
{ "providers": [
  { "name": "SmartConnect", "identities": [ "operator" ] },
  { "name": "Rig_Sensors", "identities": [ "operator", "driller" ] }
] }
```

The name is the provider's name as the Blackboard makes it IRI-safe: a blank and the characters an IRI cannot carry become underscores (`Rig Sensors` is `Rig_Sensors`). `make-secrets.sh --provider NAME` writes an entry bound to every `--user`, `--provider NAME=USER,USER` to those users. Both processes read the file at start: `docker compose restart semantic realtime` after a change. A manifest from a hub peer carries no caller and is let through (decision D-86).

## 6. Replication through a hub

Set `DWIS_HUB_URL` in `.env` to the hub's address (`http://hub.example.com/blackboard/applications`, the path the rigs use), `DWIS_HUB_GROUP` to the group and `DWIS_HUB_SITE` to this Blackboard's name in it, `DWIS_HUB_PASSWORD` to the group's write password when it has one; `docker compose up -d` recreates the process. The values and manifests of this Blackboard then reach the other members of the group and theirs arrive here (specification section 6). The process reconnects by itself when the hub goes away. The hub's own credentials are an open point of the design (D-80): the group password travels over the hub's TLS.

## 7. The lab profile

```bash
docker compose -f compose.yaml -f lab.yaml up -d
./wait.sh -f compose.yaml -f lab.yaml
```

The same stack without security (specification 7, decision D-69): no secrets folder, a `None` endpoint with anonymous users, plain HTTP inside, and every port published on this machine only (48030, 8080 and 8081 for the semantic service's HTTP API and gRPC service, 3030 for the store; `DWIS_PORT`, `DWIS_API_PORT`, `DWIS_GRPC_PORT` and `DWIS_STORE_PORT` in `.env` move them). For a developer's machine or a demo, not for a rig. `DWIS_BIND=0.0.0.0` in `.env` publishes the ports on every interface: a Blackboard that accepts any participant, with no security at all (decision D-89 of the design repository). The three samples of [DWIS-Blackboard-Samples](https://github.com/D-WIS/DWIS-Blackboard-Samples) run unchanged against it (`../compose/samples.sh` from a checkout, with `dotnet` 8 and 10), and so does any client of the old server. Stop it with `down -v` before starting the production profile: the volumes hold a lab certificate and a store without the password.

## 8. Several Blackboards on one machine

A Blackboard is one compose project: its four containers, its network and its volumes carry the project name. For a second one, copy this folder (without `secrets/`) and give the copy its own `COMPOSE_PROJECT_NAME` and `DWIS_PORT` in `.env` (and, for a lab, `DWIS_API_PORT`, `DWIS_GRPC_PORT` and `DWIS_STORE_PORT`); then make its secrets and start it from that folder as above (decision D-87 of the design repository). The two share nothing: the names of the containers, the network and the volumes are `NAME-realtime-1`, `NAME_default`, `NAME_fuseki-databases`. A tool run on a Blackboard's network names that network (`--network NAME_default`) and that port. The old server's Blackboards of the DWIS-Docker app live next to them on their own ports.

## 9. Updating and stopping

A new version: change `DWIS_VERSION` in `.env`, then `docker compose pull && docker compose up -d`. The store's data stays in the volume `dwis-blackboard-rig_fuseki-databases`, the process's PKI (its own certificate store, the trusted folder apart) in `dwis-blackboard-rig_realtime-pki`. `docker compose down` stops everything and keeps the volumes; `down -v` removes them too (the store's manifests with them: a new start is an empty Blackboard, and the processes create the folders and variables of the manifests injected again).

The images carry OCI labels with their version and source commit (`docker inspect digiwells/dwis.blackboard.realtime:1.0.0-alpha.1`), and every release page lists the SBOM of each image.

## What this folder is not

It is not the entry of the D-WIS Docker manager ([DWIS-Docker](https://github.com/D-WIS/DWIS-Docker)), which runs one container per module today; [docker-manager/README.md](docker-manager/README.md) drafts that entry from this folder for the owner of that repository.
