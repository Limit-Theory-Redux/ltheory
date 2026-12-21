# Build: a release binary of the relay.
FROM rust:1-bookworm AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo build --release --locked && mkdir /data-empty

# Run: a minimal image (TLS roots are built into the binary), as non-root.
FROM gcr.io/distroless/cc-debian12:nonroot
LABEL org.opencontainers.image.source="https://github.com/modulated/limit_theory_redux"
LABEL org.opencontainers.image.description="Files Meridian crash reports as GitHub issues"
COPY --from=build /src/target/release/crash-relay /usr/local/bin/crash-relay
# An empty /data owned by the non-root user, so a fresh named volume is writable
COPY --from=build --chown=65532:65532 /data-empty /data
ENV BIND=0.0.0.0:8787 DATA_DIR=/data
EXPOSE 8787
VOLUME /data
ENTRYPOINT ["/usr/local/bin/crash-relay"]
