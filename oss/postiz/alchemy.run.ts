import * as Cloudflare from "@alchemy.run/cloudflare";
import * as Hetzner from "@alchemy.run/hetzner";
import * as Alchemy from "alchemy";
import * as Effect from "effect/Effect";
import * as Layer from "effect/Layer";
import "varlock/auto-load";
import { ENV } from "varlock/env";

import { PostzDNS } from "@/infra/dns";
import { PostizInfra } from "@/infra/server";
import { PostizStorage } from "@/infra/storage";

export default Alchemy.Stack(
  "postiz",
  {
    // oxlint-disable-next-line effecttsgo/layer-merge-all-with-dependencies -- Alchemy provider collections are independent layers.
    providers: Layer.mergeAll(Hetzner.providers(), Cloudflare.providers()),
    state: Cloudflare.state({ workerName: "postiz-state" }),
  },
  Effect.gen(function* () {
    const infra = yield* PostizInfra;
    const storage = yield* PostizStorage;
    const dns = yield* PostzDNS;

    return {
      postiz: {
        ipv4: infra.server.ipv4,
        volumeDevice: infra.attachment.linuxDevice,
        appHostname: ENV.APP_HOSTNAME,
        mediaHostname: ENV.MEDIA_HOSTNAME,
        mediaUrl: `https://${ENV.MEDIA_HOSTNAME}`,
        mediaBucket: storage.media.bucketName,
        backupBucket: storage.backups.bucketName,
        tunnelId: dns.tunnel.tunnelId,
      },
    };
  })
);
