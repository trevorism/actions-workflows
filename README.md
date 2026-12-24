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

## AOT cache

A service opts in by naming a JDK AOT cache in its `app.yaml` entrypoint:

```yaml
entrypoint: java -XX:TieredStopAtLevel=1 -XX:AOTCache=app.aot -jar memory-all.jar
```

`deploy.yml` then trains the cache before deploying: the `train-aot-cache` action starts the staged jar offline
(`--network none`) in the App Engine java25 runtime image, with the entrypoint's own JVM flags, and stages the cache
beside the jar. The entrypoint must be a plain `java ...` command.

The JVM rejects a cache whose JDK build or jar timestamp differs from training, and a rejected cache also disables
default class data sharing, which pushes F1 instances over their memory limit. So the action pins the jar to the
timestamp App Engine's buildpacks give deployed files (1980-01-01T00:00:01Z) and rewrites the staged entrypoint to
use the cache only when the instance's JDK `release` file and the jar timestamp match training; otherwise the app
starts without it. If training fails the flag is dropped and the app deploys without a cache.

On F1, pair the cache with `-XX:TieredStopAtLevel=1`: the cache carries method profiles, so C2 compiles hot code all at
once after startup, and that burst pushed memory over its limit. With C1 only, memory became ready in 2.6 s instead
of 5.3 s with no memory kills. Services with heavy computation, such as auth-provider's password hashing, keep C2.
