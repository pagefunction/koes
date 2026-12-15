import * as Hetzner from "@alchemy.run/hetzner";

/**
 * @see https://tailscale.com/docs/install/cloud/hetzner
 */
export const PostizFirewall = Hetzner.Firewall("postiz-firewall", {
  name: "postiz-firewall",
  // Why :: Cloudflare Tunnel handles public traffic; only Tailscale WireGuard is public.
  rules: [
    {
      description: "Tailscale WireGuard",
      direction: "in",
      protocol: "udp",
      port: "41641",
      sourceIps: ["0.0.0.0/0", "::/0"],
    },
  ],
});
