import * as Hetzner from "@alchemy.run/hetzner";
import * as Alchemy from "alchemy";
import * as Effect from "effect/Effect";

import { Keyway } from "@/infra/server";

export default Alchemy.Stack(
  "keyway",
  {
    providers: Hetzner.providers(),
    state: Alchemy.localState(),
  },
  Effect.gen(function* () {
    const server = yield* Keyway;

    return {
      keyway: {
        ipv4: server.ipv4,
      },
    };
  })
);
