import * as Cloudflare from "@alchemy.run/cloudflare";
import * as Output from "alchemy/Output";
import * as Effect from "effect/Effect";
import "varlock/auto-load";
import { ENV } from "varlock/env";

const zone = Cloudflare.Zone.Zone.lookup({ name: ENV.CLOUDFLARE_ZONE });

export const PostzDNS = Effect.gen(function* () {
  // Why :: Remote-managed ingress keeps the public hostname stable across server replacement.
  const tunnel = yield* Cloudflare.Tunnel.Tunnel("postiz-tunnel", {
    name: "postiz",
    configSrc: "cloudflare",
    ingress: [
      {
        hostname: ENV.APP_HOSTNAME,
        service: "http://127.0.0.1:5000",
        originRequest: {
          httpHostHeader: ENV.APP_HOSTNAME,
        },
      },
      { service: "http_status:404" },
    ],
    originRequest: {
      connectTimeout: 30,
      keepAliveConnections: 100,
      keepAliveTimeout: 90,
      tcpKeepAlive: 30,
    },
  });

  const record = yield* Cloudflare.DNS.Record("postiz-dns", {
    zoneId: zone.zoneId,
    name: ENV.APP_HOSTNAME,
    type: "CNAME",
    content: Output.interpolate`${tunnel.tunnelId}.cfargotunnel.com`,
    proxied: true,
    ttl: 1,
    comment: "Postiz application",
  });

  return { tunnel, record };
});
