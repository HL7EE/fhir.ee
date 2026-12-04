# fhir-ee-sync container: tools only. The sync script itself runs from the repository clone in
# /srv/fhir.ee/repo, so changes to it take effect without rebuilding the image.
FROM alpine:3.20
RUN apk add --no-cache bash git curl jq coreutils tar util-linux findutils ca-certificates
COPY loop.sh /usr/local/bin/fhir-ee-sync-loop
ENV BASE=/srv/fhir.ee \
    HOME=/tmp
ENTRYPOINT ["/usr/local/bin/fhir-ee-sync-loop"]
