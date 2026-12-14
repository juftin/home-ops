# Camply development deployment plan

Use the existing app directory ApplicationSet and external Envoy wildcard route. Deploy
the Camply Web chart in `camply-dev` with namespace-local storage, session login, and
credentials generated once by External Secrets Operator.

Track the image digest behind the upstream `latest` tag with a scoped Renovate rule.
Run the normal PR checks before merging each digest update. A digest update changes
both the workload image and the chart's migration Job name.

Verify the rendered workloads and route locally. After merge, check the public API and
Pages-origin requests before setting the Wrangler preview API origin in Camply Web.
