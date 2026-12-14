import * as Hetzner from "@alchemy.run/hetzner";

/**
 * @see https://tailscale.com/docs/install/cloud/hetzner
 */
export const Tailscale = Hetzner.Firewall("tailscale", {
  // Why :: Only WireGuard UDP is public; the proxy port and SSH arrive over the tailnet.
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
