import { readFileSync } from "node:fs";

import * as Hetzner from "@alchemy.run/hetzner";
import * as Effect from "effect/Effect";
import "varlock/auto-load";
import { ENV } from "varlock/env";

import { PostizFirewall } from "./network";

const userData = readFileSync(
  new URL("cloud-init.yaml", import.meta.url),
  "utf-8"
)
  .replaceAll("<TAILSCALE_AUTH_KEY>", ENV.TAILSCALE_AUTH_KEY)
  .replaceAll("<TAILSCALE_TAG>", ENV.TAILSCALE_TAG)
  .replaceAll("<USERNAME>", ENV.USERNAME);

export const PostizInfra = Effect.gen(function* () {
  const firewall = yield* PostizFirewall;

  // Why :: Tailscale SSH handles admin; default bootstrap avoids Hetzner emailing a root password.
  const server = yield* Hetzner.Server("postiz", {
    name: "postiz",
    serverType: "cpx32",
    image: "ubuntu-24.04",
    location: "hel1",
    firewalls: [firewall],
    userData,
  });

  // Why :: Separate from the system disk so server replacement keeps database state.
  const volume = yield* Hetzner.Volume("postiz-data", {
    name: "postiz-data",
    size: 50,
    format: "ext4",
    location: "hel1",
  });

  // Why :: Ansible owns the /srv/postiz mount; automount would put it under /mnt.
  const attachment = yield* Hetzner.VolumeAttachment("postiz-data-attach", {
    volume,
    server,
    automount: false,
  });

  return { server, volume, attachment };
});
