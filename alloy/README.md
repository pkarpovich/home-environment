# Alloy

Grafana Alloy runs on the host from the `apt.grafana.com` package, not in a container. `hosts/<host>/config.alloy` is the config of that host; the autodeploy timer does not install it.

```
git pull && sudo ./alloy/install.sh alpha
```

The script checks the syntax, installs the file as `root:alloy` mode 640 and reloads the service.

## alpha

- node and container metrics go to Prometheus by remote write;
- `loki.source.syslog "devices"` takes RFC 5424 syslog over UDP on port 5514 and writes it to the local Loki. Alloy runs as the `alloy` user, so the port is not 514. Each datagram is one message, the receive time is the log time (a device without a clock sends `-` as the timestamp), APP-NAME becomes `component`, HOSTNAME becomes `host`, and the severity becomes `level` (`informational` -> `info`, `warning` -> `warn`). APP-NAME `voice-esp32` (the tuclaw voice device) also gets `app=tuclaw`.
