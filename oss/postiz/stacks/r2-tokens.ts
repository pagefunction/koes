import * as Cloudflare from "@alchemy.run/cloudflare";
import * as Alchemy from "alchemy";
import * as Output from "alchemy/Output";
import { sha256 } from "alchemy/Util/sha256";
import * as Effect from "effect/Effect";
import * as Redacted from "effect/Redacted";
import "varlock/auto-load";
import { ENV } from "varlock/env";

const accountId = ENV.CLOUDFLARE_ACCOUNT_ID;

const bucketPolicy = (bucketName: string): Cloudflare.ApiToken.Policy => ({
  effect: "allow",
  permissionGroups: [
    "Workers R2 Storage Bucket Item Read",
    "Workers R2 Storage Bucket Item Write",
  ],
  resources: {
    [`com.cloudflare.edge.r2.bucket.${accountId}_default_${bucketName}`]: "*",
  },
});

const mintToken = (logicalId: string, name: string, bucketName: string) =>
  Effect.gen(function* () {
    // Why :: R2 derives S3 credentials from the account token: access key is tokenId, secret is sha256(token value).
    const token = yield* Cloudflare.ApiToken.AccountApiToken(logicalId, {
      name,
      accountId,
      policies: [bucketPolicy(bucketName)],
    });

    const secretAccessKey = token.value.pipe(
      Output.mapEffect((value) =>
        value.pipe(
          Redacted.value,
          sha256,
          Effect.map((secret) => Redacted.make(secret))
        )
      )
    );

    return {
      bucket: bucketName,
      accessKeyId: token.tokenId,
      secretAccessKey,
    };
  });

export default Alchemy.Stack(
  "postiz-r2-tokens",
  {
    providers: Cloudflare.providers(),
    state: Cloudflare.state({ workerName: "postiz-state" }),
  },
  Effect.gen(function* () {
    const media = yield* mintToken(
      "postiz-media-token",
      "postiz-media-r2",
      "postiz-media"
    );
    const backups = yield* mintToken(
      "postiz-backups-token",
      "postiz-backups-r2",
      "postiz-backups"
    );

    return {
      r2Tokens: {
        accountId,
        media,
        backups,
      },
    };
  })
);
