FROM scratch
COPY --chmod=0555 tungo-telemetry /tungo-telemetry
USER 65532:65532
ENTRYPOINT ["/tungo-telemetry","-db","/data/reports.db"]
