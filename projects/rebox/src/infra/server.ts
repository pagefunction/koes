import { readFileSync } from "node:fs";

import * as Hetzner from "@alchemy.run/hetzner";
import * as Effect from "effect/Effect";
import "varlock/auto-load";
import { ENV } from "varlock/env";

import { Tailscale } from "./firewalls";

const userData = readFileSync(
  new URL("cloud-init.yaml", import.meta.url),
  "utf-8"
)
  .replaceAll("<TAILSCALE_AUTH_KEY>", ENV.TAILSCALE_AUTH_KEY)
  .replaceAll("<SSH_PUBLIC_KEY>", ENV.SSH_PUBLIC_KEY)
  .replaceAll("<USERNAME>", ENV.USERNAME);

export const Rebox = Effect.gen(function* () {
  // Why :: Server reads only `id`; yield the resource, not its declaration Effect.
  const firewall = yield* Tailscale;

  return yield* Hetzner.Server("rebox", {
    name: "rebox",
    serverType: "cpx02",
    image: "ubuntu-24.04",
    location: "hel1",
    firewalls: [firewall],
    userData,
  });
});
