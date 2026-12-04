# Workspace app switcher

## User story

An administrator opens one Workspace hostname and switches between homelab applications from its sidebar. The browser-facing portal URL uses opaque aliases for individual apps, and the selected app can fill the window with Workspace navigation hidden.

## Acceptance criteria

- **FR-001** Workspace uses the existing admin Google SSO policy and the cluster's domain configuration.
- **FR-002** Workspace offers T3 Code and AgentsView as initial entries. Their portal fragments and proxy prefixes use opaque aliases, and the browser loads the embedded apps through Workspace.
- **FR-003** T3 Code retains browser pairing and can establish its live WebSocket through Workspace. The existing app endpoints continue to work.
- **FR-004** The app frame supports the portal's fullscreen layout and in-app fullscreen controls.
- **FR-005** Git defines app entries and network access. Only Pomerium can reach Workspace on the service port, and Workspace may connect only to DNS and the designated app ports.

## Scope

The initial app list covers the two coding-related apps above. Additional entries can follow the same documented GitOps pattern.
