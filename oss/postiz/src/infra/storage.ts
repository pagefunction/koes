import * as Cloudflare from "@alchemy.run/cloudflare";
import * as Effect from "effect/Effect";
import "varlock/auto-load";
import { ENV } from "varlock/env";

const zone = Cloudflare.Zone.Zone.lookup({ name: ENV.CLOUDFLARE_ZONE });

const abortIncompleteMultipartUploads = {
  id: "abort-incomplete-multipart-uploads",
  abortMultipartUploadsTransition: {
    condition: { type: "Age" as const, maxAge: 86_400 },
  },
};

export const PostizStorage = Effect.gen(function* () {
  // Why :: The public custom domain is read-only; uploads use a scoped token from Infisical.
  const media = yield* Cloudflare.R2.Bucket("postiz-media", {
    name: "postiz-media",
    forceDestroy: false,
    publicAccess: false,
    domains: [
      {
        name: ENV.MEDIA_HOSTNAME,
        zone,
        enabled: true,
        minTLS: "1.2",
      },
    ],
    cors: [
      {
        id: "postiz-app",
        allowedMethods: ["GET", "POST", "HEAD", "PUT", "DELETE"],
        allowedOrigins: [`https://${ENV.APP_HOSTNAME}`],
        allowedHeaders: [
          "Authorization",
          "x-amz-date",
          "x-amz-content-sha256",
          "content-type",
        ],
        exposeHeaders: ["ETag", "Location"],
        maxAgeSeconds: 3600,
      },
    ],
    lifecycleRules: [abortIncompleteMultipartUploads],
  });

  // Why :: Backups need their own private bucket and separate credentials.
  const backups = yield* Cloudflare.R2.Bucket("postiz-backups", {
    name: "postiz-backups",
    forceDestroy: false,
    publicAccess: false,
    lifecycleRules: [abortIncompleteMultipartUploads],
  });

  return { media, backups };
});
