# The Docker-manager entry for the Rig Edition: a draft

[DWIS-Docker](https://github.com/D-WIS/DWIS-Docker) is the D-WIS container manager: a web UI that creates, starts and updates the D-WIS containers on one Docker engine from a catalogue (`src/DWIS.Docker/DWIS.Docker.Core/Catalog/ModuleCatalog.cs`). Its "Default Blackboard" is one container, `digiwells/ddhubserver:latest`, port 48030, and every module of the catalogue is one container too (`ModuleDefinition`: an image, a container name, a folder under the volumes root mounted at `/home`, a port). This page drafts the entry the Rig Edition needs, from [`../compose.yaml`](../compose.yaml), so that the owner of DWIS-Docker can decide how to take it in (decision D-83 of the design repository: a draft here, or a pull request there). Nothing here changes DWIS-Docker.

## What the entry has to say

The Rig Edition Blackboard is four containers on one network, started in order, not one:

| Container | Image | Role | Waits for | Ports | Mounts |
|---|---|---|---|---|---|
| `fuseki` | `digiwells/dwis.blackboard.fuseki:VERSION` | the store | nothing; health `wget …/$/ping` with the password | none published (3030 and 3043 on the network) | volume `fuseki-databases` at `/fuseki/databases`; `secrets/fuseki` at `/secrets` |
| `vocabulary` | `digiwells/dwis.blackboard.vocabulary:VERSION` | loads the vocabulary, exits 0 | `fuseki` healthy | none | volume `config` at `/config`; `secrets` at `/secrets` |
| `semantic` | `digiwells/dwis.blackboard.semantic:VERSION` | the semantic service | `fuseki` healthy, `vocabulary` exited 0 | none published (8080 and 8081 on the network) | volume `config` at `/config`; `secrets` at `/secrets` |
| `realtime` | `digiwells/dwis.blackboard.realtime:VERSION` | the OPC UA server | `semantic` started (it retries until the service answers) | `48030` | volume `realtime-pki` at `/app/pki`; `secrets` at `/secrets`; `secrets/trusted` at `/app/pki/trusted/certs` |

The environment of each container is in `compose.yaml`, production profile (`DWIS_PROFILE=production`, the certificate files, the users file, the providers file, the hub settings) or lab profile (`lab.yaml`: `DWIS_PROFILE=lab`, plain HTTP, no secrets). The one folder the manager would own, under its volumes root as every module's (`C:\Volumes\DWISBlackboardRigEdition\`), holds `.env` (the version, the host name, the hub) and `secrets/` as `make-secrets.sh` makes it; the manager's "configuration file" of this module is `.env`, and the secrets are made once by the operator with the script (or by the manager running the same steps).

The order and the health conditions matter: the loader must have exited 0 before the semantic service starts (it reads the vocabulary at start-up), and a `docker run` sequence has to wait for that. The real-time process needs nothing waited for: it retries the semantic service until it answers.

## Three ways to take it in

1. **A composite module in the catalogue** (recommended): a `ModuleDefinition` kind that holds several container specs with their order and wait conditions, built by the existing `ContainerSpecBuilder` one container at a time on a network of its own, shown as one row of the Standard setup tab ("Blackboard Rig Edition", category Blackboards, port 48030) whose state is the state of its four containers. The specs are the table above; the "copy docker run command" button would copy the five commands of the next section. The replication settings of the manager (hub, group, write password) map onto `DWIS_HUB_URL`, `DWIS_HUB_GROUP` and `DWIS_HUB_PASSWORD`.
2. **The manager drives compose**: the manager's image gets the compose plugin and runs `docker compose -f /home/DWISBlackboardRigEdition/compose.yaml up -d` through its engine socket, with this folder copied there. Least code, but the manager's own state model (one container per row) does not see the four containers as one, and compose must be in the manager's image.
3. **Outside the manager**: the deploy folder is the way to run the Rig Edition until it replaces `ddhubserver`; the manager's Blackboards tab keeps the old server. Nothing to build; the two Blackboards live side by side on different ports.

## The `docker run` equivalent, for the record

What the manager's "copy docker run command" would give for a production deployment in the folder `C:\Volumes\DWISBlackboardRigEdition` (the names and volumes of `compose.yaml`, the version `1.0.0-alpha.1`, Windows paths):

```bash
docker network create dwis-blackboard-rig
docker volume create dwis-blackboard-rig_fuseki-databases
docker volume create dwis-blackboard-rig_realtime-pki
docker volume create dwis-blackboard-rig_config

docker run -d --name dwis-rig-fuseki --network dwis-blackboard-rig --network-alias fuseki --restart unless-stopped \
  -e "JAVA_OPTIONS=-Xmx2g -Xms512m" \
  -v dwis-blackboard-rig_fuseki-databases:/fuseki/databases -v C:\Volumes\DWISBlackboardRigEdition\secrets\fuseki:/secrets:ro \
  --health-cmd "wget -q -O /dev/null \"http://dwis-semantic:$(sed 's/^[^:]*: *//' /secrets/passwd)@localhost:3030/$/ping\"" --health-interval 5s --health-timeout 3s --health-retries 12 --health-start-period 10s \
  digiwells/dwis.blackboard.fuseki:1.0.0-alpha.1 --config /fuseki/config/dwis.ttl --https=/secrets/https.json --httpsPort=3043 --passwd=/secrets/passwd --auth=basic

# once dwis-rig-fuseki is healthy:
docker run --rm --name dwis-rig-vocabulary --network dwis-blackboard-rig \
  -e FUSEKI_URL=https://fuseki:3043 -e FUSEKI_CA=/secrets/deployment.crt -e FUSEKI_USER=dwis-semantic -e FUSEKI_PASSWORD_FILE=/secrets/store-password -e POLICY_DIR=/config \
  -v dwis-blackboard-rig_config:/config -v C:\Volumes\DWISBlackboardRigEdition\secrets:/secrets:ro \
  digiwells/dwis.blackboard.vocabulary:1.0.0-alpha.1

# once the loader exited 0:
docker run -d --name dwis-rig-semantic --network dwis-blackboard-rig --network-alias semantic --restart unless-stopped \
  -e DWIS_PROFILE=production -e DWIS__Store__BaseUrl=https://fuseki:3043/ -e DWIS__Store__Username=dwis-semantic -e DWIS__Store__PasswordFile=/secrets/store-password \
  -e DWIS__Vocabulary__Version=2026-10-14 -e DWIS__Validation__PolicyFile=/config/validation-policy.json \
  -e DWIS__Semantic__Certificate__File=/secrets/deployment.crt -e DWIS__Semantic__Certificate__KeyFile=/secrets/deployment.key -e DWIS__Semantic__Providers__File=/secrets/providers.json \
  -v dwis-blackboard-rig_config:/config:ro -v C:\Volumes\DWISBlackboardRigEdition\secrets:/secrets:ro \
  digiwells/dwis.blackboard.semantic:1.0.0-alpha.1

docker run -d --name dwis-rig-realtime --hostname realtime --network dwis-blackboard-rig --network-alias realtime --restart unless-stopped -p 48030:48030 \
  -e DWIS_PROFILE=production -e DWIS__RealTime__SemanticAddress=https://semantic:8081 -e DWIS__RealTime__EndpointUrl=opc.tcp://HOST:48030 \
  -e DWIS__RealTime__Certificate__File=/secrets/deployment.crt -e DWIS__RealTime__Certificate__KeyFile=/secrets/deployment.key \
  -e DWIS__RealTime__Users__File=/secrets/users.json -e DWIS__RealTime__Providers__File=/secrets/providers.json \
  -e DWIS__RealTime__Hub__Url= -e DWIS__RealTime__Hub__Group=default -e DWIS__RealTime__Hub__Site=rig \
  -v dwis-blackboard-rig_realtime-pki:/app/pki -v C:\Volumes\DWISBlackboardRigEdition\secrets:/secrets:ro -v C:\Volumes\DWISBlackboardRigEdition\secrets\trusted:/app/pki/trusted/certs:ro \
  digiwells/dwis.blackboard.realtime:1.0.0-alpha.1
```

The manager labels its containers (`dwis.module`); the four would carry `dwis.module=blackboard-rig-edition`. An update is the same sequence with a new version and the volumes kept; the store's data and the process's PKI survive it.
