# Image for the Argo CD smoke test hook (k8s/smoke-test-job.yaml).
# Small: just a shell, curl and jq.
FROM alpine:3.22

RUN apk add --no-cache curl jq

COPY smoke-test.sh /usr/local/bin/smoke-test.sh
RUN chmod 0755 /usr/local/bin/smoke-test.sh

# Don't run as root.
USER 10001

ENTRYPOINT ["/usr/local/bin/smoke-test.sh"]
