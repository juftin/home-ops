# Workspace implementation plan

Deploy the pinned Muximux container with the existing app-template chart. Read the application list from a generated ConfigMap and use an ephemeral volume for runtime files. Run the image's binary as a non-root user. Put `workspace.${SECRET_DOMAIN}` behind Cloudflare Tunnel and the existing Pomerium `admins` route policy.

Muximux proxies explicit ClusterIP services. The opaque app names determine both portal fragments and frame proxy prefixes. Use namespace and workload selectors to allow ingress from Pomerium and egress only to the app ports and cluster DNS. Add Workspace to the existing back-end ingress allowlists. Keep T3 Code pairing under the Workspace origin. OpenClaw seeds both trusted origins on fresh installs and adds a missing origin through its configuration CLI on existing installs. The Workspace Argo CD frame uses Argo CD's existing local login form.

Use the repository lint and render tasks and a local test of the pinned proxy and T3 Code server. Document the live Google SSO check and fullscreen controls.
