# KEDA cluster scaling

Install KEDA as a cluster-wide GitOps-managed operator so workloads can opt in to event-driven autoscaling. Existing workloads must retain their current replica behavior until explicit scaling policies are added.

Acceptance criteria: ArgoCD discovers KEDA before application workloads, the official Helm chart renders its operator, metrics API and CRDs, and the cluster's existing resource metrics server remains in place. Document how to opt in and verify the installation.
