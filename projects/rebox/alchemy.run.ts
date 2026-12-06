import * as Hetzner from "@alchemy.run/hetzner";
import * as Alchemy from "alchemy";
import * as Effect from "effect/Effect";

import { Rebox } from "@/infra/server";

export default Alchemy.Stack(
  "rebox",
  {
    providers: Hetzner.providers(),
    state: Alchemy.localState(),
  },
  Effect.gen(function* () {
    const server = yield* Rebox;

    return {
      rebox: {
        ipv4: server.ipv4,
      },
    };
  })
);
