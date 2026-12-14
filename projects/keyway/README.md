# keyway

a private proxy for infisical agent vault.

agents need API keys to do useful work. handing them the real keys means one leaked container or one bad prompt exposes your accounts. keyway sits between the agent and the API: the agent sends a session token, keyway asks infisical for that session's credential, attaches it, and forwards the request. the agent never holds the secret.

keyway runs on its own hetzner host, away from the agents. the proxy token is the reason. with the proxy on the same machine, an agent could read the token and create a session for any access bundle the proxy can reach.

## how it works

```text
agent -> keyway:17323 over tailscale -> upstream api
```

cloud-init handles first boot only: the login user, tailscale, and the firewall. ansible installs the latest stable infisical cli from its repo, writes the systemd unit and the proxy token, then starts the service. the token can change without rebuilding the host: update `.env`, run `mise run configure`, and the handler restarts the proxy.

## usage

```sh
mise run deploy      # provision the host
mise run configure   # install and start the proxy
mise run destroy     # remove the host
```

copy `.env.example` to `.env` and fill it in. `INFISICAL_DOMAIN` is your instance URL; use `https://app.infisical.com` for US Cloud. create the proxy in infisical under your agent vault project, then copy its token from the dialog; infisical shows it once.

`configure` logs in as `USERNAME` over tailscale ssh, so the tailnet policy needs a network grant and an `ssh` rule for `tag:keyway`. merge these into the policy file:

```json
{
  "grants": [
    {
      "src": ["tag:rebox"],
      "dst": ["tag:keyway"],
      "ip": ["tcp:17323"]
    },
    {
      "src": ["autogroup:admin"],
      "dst": ["tag:keyway"],
      "ip": ["tcp:22"]
    }
  ],
  "ssh": [
    {
      "action": "accept",
      "src": ["autogroup:admin"],
      "dst": ["tag:keyway"],
      "users": ["<USERNAME>"]
    }
  ],
  "tagOwners": {
    "tag:keyway": ["autogroup:admin"]
  }
}
```

the auth key must be allowed to claim `tag:keyway`; if the join fails, cloud-init leaves the host up and the Hetzner console is the way in. agents reach the proxy at `keyway:17323` (MagicDNS resolves the name) once their source has a grant like the one above, so add one for each agent network.

## agents

install the infisical cli on each agent host, then start the agent through the proxy with a session token:

```sh
infisical agent-vault run \
  --proxy=keyway:17323 \
  --session-token=<token> \
  -- opencode
```

`run` sets `HTTP_PROXY` and `HTTPS_PROXY`, writes the proxy's CA where the client trusts it, and passes the session token. you can also set `INFISICAL_AGENT_VAULT_PROXY_ADDRESS=keyway:17323` and skip `--proxy`.

## stack

the initial implementation uses:

- [hetzner cloud](https://www.hetzner.com/cloud/) for the host
- [alchemy](https://alchemy.run/) for infrastructure provisioning and lifecycle management
- [ansible](https://docs.ansible.com/) for machine configuration
- [tailscale](https://tailscale.com/) for private networking and ssh
- [mise](https://mise.jdx.dev/) for tool versions and task execution
- [infisical agent vault](https://infisical.com/docs/documentation/platform/agent-vault/overview) for the proxy

## status

one shared proxy for agents on the tailnet. per-agent proxies on sandbox platforms are out of scope; the infisical docs cover that setup separately.
