# actions-workflows

Gradle based github actions. These are used by Trevorism projects to build, test, and deploy applications.

[Examples](/examples) shows how to invoke the common workflows

## App version

`pipeline.yml` and `deploy.yml` resolve the deployed App Engine version id in this order:

1. The `version` input, when the caller supplies one.
2. `appVersion` in the repo's `gradle.properties`, with dots converted to dashes (`1.2.3` becomes `1-2-3`).

If neither is present the deploy fails rather than guessing.

## PR environments

`pipeline.yml` deploys each pull request to its own non-promoted App Engine version named
`pr-<number>`, and deletes it when the PR closes.

Each candidate runs on a single instance: the `prepare-candidate-app-yaml` action sets `max_instances: 1` in
the staged `app.yaml` (leaving `manual_scaling` alone). PR versions of auth-provider sign with a key generated per
instance, so a token issued by one instance is refused by another; one instance keeps acceptance deterministic.

## Release deployer

Callers of `pipeline.yml` or `deploy.yml` can set `release_service_account` to deploy promoted versions as a
different service account than pull request candidates. Unpromoted candidates always deploy as
`github-<gcp_project>@<gcp_project>.iam.gserviceaccount.com`, and any `service_account:` line is removed from
their staged `app.yaml`, so they run as the default App Engine service account. auth-provider uses this so only
master can deploy code that runs as `token-signer`.
