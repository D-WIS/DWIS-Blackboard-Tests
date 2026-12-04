# Image digiwells/dwis.blackboard.vocabulary (M5.11, DWIS-Blackboard-DevKit issue 1): the pinned vocabulary and
# shapes, their closure, the unit and quantity individuals, the validation policy and the loader of compose/, so
# that a stack elsewhere (the DevKit's lab-in-a-box) loads the same vocabulary without a checkout of this
# repository. One shot: it loads the vocabulary into the Fuseki at FUSEKI_URL and exits 0 once checked, exactly as
# the vocabulary service of compose/compose.yaml does with the mounted files (that service keeps the mounts, so that
# an edit of the fixtures on this machine loads without a rebuild). With POLICY_DIR naming a mounted folder it also
# copies the validation policy there for the semantic service (/config/validation-policy.json).
# Build from the repository root (the .dockerignore there keeps the context to the files below):
#   docker build -f vocabulary/Dockerfile -t digiwells/dwis.blackboard.vocabulary:dev .
FROM curlimages/curl:8.23.0
USER root
COPY fixtures/vocabulary/ /vocabulary/
COPY compose/load-vocabulary.sh /load-vocabulary.sh
# /config is where a stack mounts the folder the policy is copied to; made here so that a named volume mounted
# there belongs to the loader's user.
RUN chmod -R a+rX /vocabulary && chmod a+r /load-vocabulary.sh && mkdir -p /config && chown curl_user:curl_group /config
# The fixes Alpine shipped after the curl base tag was cut (busybox, krb5, ...): the scan of the workflows fails on them
# otherwise (Trivy, HIGH and CRITICAL with a fix available), as for the Fuseki image.
RUN apk upgrade --no-cache
USER curl_user
ENV FUSEKI_URL=http://fuseki:3030 \
    VOCABULARY_DIR=/vocabulary \
    VOCABULARY_VERSION=2026-10-14 \
    VOCABULARY_CLOSURE=on
ENTRYPOINT ["/bin/sh", "/load-vocabulary.sh"]
