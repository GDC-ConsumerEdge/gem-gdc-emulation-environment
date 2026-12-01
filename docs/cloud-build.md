# Managing GEM Clusters with Cloud Build

Building a GEM cluster by hand requires installing Terraform and Ansible
locally, then holding a terminal open for the length of a cluster build. GEM
ships two Cloud Build pipelines that do the same work in GCP instead, which
makes builds repeatable and visible to everyone with access to your GCP project.

| Pipeline         | Config                                                                                          | Purpose                                   |
| :--------------- | :---------------------------------------------------------------------------------------------- | :---------------------------------------- |
| Cluster build    | [`cloudbuild/cluster-build.cloudbuild.yaml`](../cloudbuild/cluster-build.cloudbuild.yaml)       | Provisions and configures one GEM cluster |
| Cluster teardown | [`cloudbuild/cluster-teardown.cloudbuild.yaml`](../cloudbuild/cluster-teardown.cloudbuild.yaml) | Resets and destroys one GEM cluster       |

Both pipelines run the same Terraform modules and Ansible playbooks you would
run yourself, but neither creates nor manages the shared infrastructure. The GCP
project foundation and the admin workstation have to exist before you submit
your first build. Each cluster's `<cluster>-router` VM is provisioned and torn
down as part of the cluster build and teardown pipelines.

## One-time setup

Before you set up Cloud Build, make sure you have run `project-setup.sh` and
deployed the foundation and admin workstation (see
[Project Setup](project-setup.md) and
[Admin Workstation](admin-workstation.md)). You also need Terraform (see the
version constraint in
[`terraform/cloudbuild/main.tf`](../terraform/cloudbuild/main.tf)) and Ansible
installed locally (or available through the
[GEM toolbox container](../README.md#optional-gem-toolbox-container)), plus a
`gcloud` login that can impersonate `${PROVISIONING_SA_EMAIL}`.
`project-setup.sh` grants your account `roles/iam.serviceAccountTokenCreator` on
the provisioning service account to enable that impersonation.

> [!NOTE]
> Submitting a build also requires `roles/iam.serviceAccountUser` on
> `gem-cluster-builder@`, because the builds run as that service account.
> Nothing in this repository grants it, so a project Owner gets it implicitly
> and everyone else needs it granted. Without it, `gcloud builds submit` fails
> with a `PERMISSION_DENIED` on `iam.serviceAccounts.actAs`.

### 1. Apply the Cloud Build Terraform module

[`cloudbuild/setup.sh`](../cloudbuild/setup.sh) manages a Terraform run to set
up the required Cloud Build resources. It takes no flags and reads four required
environment variables:

```bash
# Required environment variables for cloudbuild/setup.sh
export PROJECT_ID=your-gcp-project-id
export TF_STATE_BUCKET=gem-${PROJECT_ID}-tfstate
export PROVISIONING_SA_EMAIL=tf-provisioner@${PROJECT_ID}.iam.gserviceaccount.com
export GEM_GCP_ZONE=us-central1-a

# Apply terraform/cloudbuild
cd ${REPO_ROOT}/cloudbuild
./setup.sh
```

`REPO_ROOT` is optional and defaults to the repository the script is running
from; the snippets throughout this page use it so you can paste them from
anywhere. `GEM_AR_LOCATION` is also optional and defaults to the region derived
from `GEM_GCP_ZONE` when unset.

The script initializes the backend at prefix `cloudbuild/state`, applies
[`terraform/cloudbuild`](../terraform/cloudbuild), and prints the remaining
setup commands to your terminal.

The GEM Cloud Build Terraform module creates a `gem-cluster-builder` service
account, an Artifact Registry repository, and an empty Secret Manager secret.
The builder account can't provision anything itself. It impersonates your
provisioning account to do that, and otherwise holds only what it needs to read
and write Terraform state, push and pull the builder image, tunnel through IAP,
and run preflight lookups. Those roles are declared in
[`iam.tf`](../terraform/cloudbuild/iam.tf), except the grant that lets it read
the SSH secret, which is in [`secrets.tf`](../terraform/cloudbuild/secrets.tf).

### 2. Publish the workstation SSH key

The build pipelines reach the admin workstation over SSH using a private key
they read from Secret Manager at build time. The GEM Cloud Build module creates
an empty secret, and the admin workstation Ansible role uploads a copy of its
SSH private key into it. Ordering matters here, so apply the GEM Cloud Build
module first, then re-run the admin workstation Ansible playbook:

```bash
# Upload the workstation SSH private key to Secret Manager
cd ${REPO_ROOT}/ansible
CLUSTER_NAME=none ansible-playbook admin-workstation.yaml
```

`CLUSTER_NAME=none` is required only because `ansible/inventory.sh` expects the
variable to be set. The workstation playbook itself does not use it.

`setup.sh` checks whether the secret has a version and prints an ACTION REQUIRED
block naming this playbook when it does not. That check is advisory: the script
still exits successfully, so watch the output.

### 3. Build the builder image

Each pipeline step runs in a custom container image built from the `builder`
target of the root [Dockerfile](../Dockerfile), which bundles the shared
toolchain without the interactive extras in the local `toolbox` target. You'll
build this image once during setup, and again whenever the root
[Dockerfile](../Dockerfile) changes.

```bash
# AR_LOCATION was printed by setup.sh in the previous step
export AR_LOCATION=$(terraform -chdir=${REPO_ROOT}/terraform/cloudbuild \
  output -raw artifact_registry_location)

# Build and publish the builder target from the repository root
gcloud builds submit \
  --config=${REPO_ROOT}/cloudbuild/builder/cloudbuild.yaml \
  --substitutions=_AR_LOCATION=${AR_LOCATION} \
  --service-account=projects/${PROJECT_ID}/serviceAccounts/gem-cluster-builder@${PROJECT_ID}.iam.gserviceaccount.com \
  ${REPO_ROOT}
```

Unlike the cluster pipelines, `builder/cloudbuild.yaml` declares no service
account of its own, so pass `--service-account` explicitly. Without it the build
falls back to the project's default Cloud Build account, which does not hold the
Artifact Registry grants this module creates. The build context must be the
repository root so Cloud Build can read the root `Dockerfile`, and
`builder/cloudbuild.yaml` passes `--target=builder` for you.

The image is tagged `latest` unless you set `_IMAGE_TAG` when building the
builder image. If you change the image tag, pass the same tag value as
`_BUILDER_TAG` when submitting a cluster build, otherwise the build pipeline
won't find the image.

## Building a cluster

Submit a cluster build with `gcloud builds submit`. `GEM_GCP_ZONE` comes from
your [project setup](project-setup.md) environment; if it is unset, the build
fails in its `setup` step. `--async` returns control to your terminal as soon as
Cloud Build accepts the job, without waiting for the build to finish:

```bash
# Submit an asynchronous cluster build
gcloud builds submit \
  --config=${REPO_ROOT}/cloudbuild/cluster-build.cloudbuild.yaml \
  --substitutions=_CLUSTER_NAME=gem-cluster-1,_AR_LOCATION=${GEM_AR_LOCATION:-${GEM_GCP_ZONE%-*}},_GEM_GCP_ZONE=${GEM_GCP_ZONE} \
  --async \
  ${REPO_ROOT}
```

> [!NOTE]
> Because `.gcloudignore` excludes `*.tfvars` from build uploads, the pipelines
> pass every Terraform input the module requires. Editing a local
> `terraform.tfvars` file has no effect on a Cloud Build run. Configure cluster
> parameters through Cloud Build substitutions instead; anything you omit falls
> back to the module default rather than your local tfvars.

## Destroying a cluster

Submit a teardown build with `cluster-teardown.cloudbuild.yaml`:

```bash
# Unregister the cluster from GKE Hub and destroy its GCP resources
gcloud builds submit \
  --config=${REPO_ROOT}/cloudbuild/cluster-teardown.cloudbuild.yaml \
  --substitutions=_CLUSTER_NAME=gem-cluster-1,_AR_LOCATION=${GEM_AR_LOCATION:-${GEM_GCP_ZONE%-*}},_GEM_GCP_ZONE=${GEM_GCP_ZONE} \
  ${REPO_ROOT}
```

## Configuration options

Substitutions are how you configure a build. These are the ones you're likely to
set:

| Substitution                                 | Default                      | Notes                                                                                                             |
| :------------------------------------------- | :--------------------------- | :---------------------------------------------------------------------------------------------------------------- |
| `_CLUSTER_NAME`                              | `gem-cluster-1`              | Names the cluster, node VMs, router VM, and fleet membership.                                                     |
| `_GEM_GCP_ZONE`                              | Required                     | Target GCP zone, for example `us-central1-a`. The region is derived by dropping the last segment (`us-central1`). |
| `_AR_LOCATION`                               | Required                     | Artifact Registry location where your builder image resides, for example `us-central1`.                           |
| `_EMULATE_GDC_VERSION`                       | Ansible default              | GDC version to emulate. When empty, defaults to the latest available version.                                     |
| `_HARDWARE_VARIANT`                          | `g2-small-64gb`              | GDC hardware configuration to emulate (see [`hardware-variants.tf`](../terraform/cluster/hardware-variants.tf)).  |
| `_DESTROY_ON_FAILURE`                        | `true`                       | Set to `false` to keep a failed cluster build around for inspection.                                              |
| `_SSH_SECRET_VERSION`                        | `latest`                     | Pin to a numeric version to roll back a rotated key.                                                              |
| `_TF_STATE_BUCKET`, `_PROVISIONING_SA_EMAIL` | Derived from `${PROJECT_ID}` | Resolved at runtime to `gem-${PROJECT_ID}-tfstate` and `tf-provisioner@${PROJECT_ID}.iam.gserviceaccount.com`.    |

> [!NOTE]
> Both the Terraform steps and `ansible/inventory.sh` read `TF_STATE_BUCKET`
> (defaulting to `gem-${PROJECT_ID}-tfstate`), and the pipeline forwards that
> variable to the admin workstation over SSH. If you override
> `_TF_STATE_BUCKET`, pass the same value on teardown and when running
> `ansible/inventory.sh` manually.

Teardown accepts the same substitutions, minus the three that only apply when
creating a cluster: `_HARDWARE_VARIANT`, `_EMULATE_GDC_VERSION`, and
`_DESTROY_ON_FAILURE`. The remaining substitutions rarely need changing and are
declared at the top of
[`cluster-build.cloudbuild.yaml`](../cloudbuild/cluster-build.cloudbuild.yaml)
and
[`cluster-teardown.cloudbuild.yaml`](../cloudbuild/cluster-teardown.cloudbuild.yaml).
If you change the Artifact Registry repository away from `gem`, pass `_AR_REPO`
to both the builder image build and every cluster build.

## Monitoring a build

`gcloud builds submit` streams output to your terminal unless you pass
`--async`. If you detached, or want to catch up on an earlier run, use
`gcloud builds`:

```bash
# Follow a build already in progress
gcloud builds log <BUILD_ID> --stream

# Find every build for one cluster
gcloud builds list --filter="tags='gem-cluster-build' AND tags='gem-cluster-1'"
```

Every build is tagged `gem-cluster-build` or `gem-cluster-delete` along with the
cluster name, and cluster builds also carry the emulated GDC version tag. Builds
carry a branch tag only when they come from a trigger; the
`gcloud builds submit` workflow above leaves it empty.

## How a build runs

Steps run sequentially, and a cluster build takes roughly 30 minutes.

| Step                     | What it does                                                                                                                                    |
| :----------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------- |
| `setup`                  | Validates inputs, derives defaults, and stages the SSH key in `/workspace`.                                                                     |
| `preflight`              | Validates cluster name length, verifies the Secret Manager SSH key matches `gem-admin-ws`, and checks for conflicting VMs or fleet memberships. |
| `terraform-apply`        | Provisions the three node VMs and `<cluster>-router`.                                                                                           |
| `ansible-create-cluster` | Runs `create-cluster.yaml`, which orchestrates `bmctl create cluster` on the admin workstation.                                                 |
| `teardown-on-failure`    | Destroys the cluster if an earlier stage failed and `_DESTROY_ON_FAILURE` is `true`.                                                            |
| `status`                 | Fails the build if any stage recorded a failure.                                                                                                |

Teardown reverses the order, running `ansible-cleanup` before
`terraform-destroy`. It has no preflight, no conditional teardown, and no status
step.

The provisioning steps do not fail the build directly. They are marked
`allowFailure`, and on error they write the name of the stage that failed to
`/workspace/state/failed-stage`. Later steps read that file, which is how
`teardown-on-failure` knows to clean up and how `status` decides the build's
exit code. This is what lets a failed build still run its own teardown, and it
is why build logs report a `failed-stage` rather than a step exiting non-zero.

A cluster build times out at 5400 seconds, with `ansible-create-cluster`
separately capped at 3600 seconds. Teardown times out at 1800 seconds. A build
killed by a timeout never reaches `teardown-on-failure`, so nothing is cleaned
up for you.

### Preflight checks

[`preflight.sh`](../cloudbuild/steps/preflight.sh) catches common errors before
provisioning starts, and aborts the build for any of the following reasons:

- The node FQDN exceeds the Kubernetes 63-character label limit
  (`len(cluster_name) + len(zone) + len(project_id) + 15 > 63`).
- The SSH private key in Secret Manager cannot be parsed, `gem-admin-ws` has no
  `workstation_pubkey` metadata, or the two keys do not match.
- Any of `<cluster>-1`, `<cluster>-2`, `<cluster>-3`, or `<cluster>-router`
  already exists as a VM.
- A fleet membership named `<cluster>` already exists.

> [!NOTE]
> `terraform/cluster` separately rejects any cluster name longer than 26
> characters. Preflight does not check for this, so in a project with a short
> name and zone an over-long name passes preflight and then fails in
> `terraform-apply`.

## Failure modes

| Symptom                                               | Cause                                                                                               | Resolution                                                                                                                                |
| :---------------------------------------------------- | :-------------------------------------------------------------------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------------------- |
| Fails at `setup` with a validation error              | `_CLUSTER_NAME`, `_GEM_GCP_ZONE`, or `_AR_LOCATION` is empty or malformed                           | Pass valid `_CLUSTER_NAME`, `_GEM_GCP_ZONE`, and `_AR_LOCATION` substitutions                                                             |
| Fails pulling the step image                          | `_AR_LOCATION` or `_BUILDER_TAG` is mismatched, or the builder image has not been built             | Check the Artifact Registry location and rebuild the builder image                                                                        |
| Fails before `setup` on secret resolution             | The SSH secret has no versions                                                                      | Re-run `admin-workstation.yaml`                                                                                                           |
| Preflight rejects the build (key mismatch)            | The Secret Manager SSH key does not match `gem-admin-ws` `workstation_pubkey` metadata              | Re-run `admin-workstation.yaml` to resynchronize Secret Manager with `gem-admin-ws`                                                       |
| Preflight rejects the build (conflict or name length) | Leftover VMs, leftover fleet membership, or a cluster name that exceeds the 63-character FQDN limit | Run the printed cleanup commands, or shorten the cluster name                                                                             |
| `failed-stage=tf-init`                                | Backend permissions, a bad state bucket, or a provider download failure                             | Check the bucket name and the impersonation grant                                                                                         |
| `failed-stage=tf-apply`                               | Quota, permissions, a Terraform error, or a held state lock                                         | Read the build log. Teardown runs unless `_DESTROY_ON_FAILURE=false`. Run `terraform force-unlock` if a previous run was killed mid-apply |
| `failed-stage=ansible-create-cluster`                 | A `bmctl` or configuration failure                                                                  | Read the build log, then check the `bmctl` log on the workstation                                                                         |
| Build hits its timeout                                | A slow or wedged cluster creation                                                                   | Clean up manually, as described below                                                                                                     |

After a failed build that was not cleaned up automatically, check what cluster
artifacts remain:

```bash
# Check for leftover cluster VMs, fleet memberships, state files, and overlay sync files
gcloud compute instances list --filter="name~'^${CLUSTER_NAME}-'"
gcloud container fleet memberships list --filter="name~'${CLUSTER_NAME}'"
gcloud storage ls gs://${TF_STATE_BUCKET}/clusters/${CLUSTER_NAME}/state/
gcloud storage ls gs://gem-${PROJECT_ID}-overlay-sync/
```

Submit a cluster teardown build to clean up orphaned resources. If the teardown
also fails, run the equivalent steps by hand:

```bash
# Reset the cluster and unregister it from GKE Hub
cd ${REPO_ROOT}
CLUSTER_NAME=${CLUSTER_NAME} ansible-playbook ansible/cleanup.yaml \
  -e cluster_name=${CLUSTER_NAME}

# terraform/cluster/backend.tf is an empty gcs block, so init has to supply it
terraform -chdir=terraform/cluster init -upgrade -reconfigure \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="prefix=clusters/${CLUSTER_NAME}/state" \
  -backend-config="impersonate_service_account=${PROVISIONING_SA_EMAIL}"

# Destroy the cluster VMs, data disks, and router VM
terraform -chdir=terraform/cluster destroy -var=cluster_name=${CLUSTER_NAME}
```

## A note on the SSH secret

The private key in `gem-cluster-builder-ssh-key` grants `gem` access to the
admin workstation and every cluster node, which amounts to cluster-admin on
every GEM cluster in the project. Restrict `roles/secretmanager.secretAccessor`
on it accordingly, and be equally careful about who can submit builds as
`gem-cluster-builder@`. To rotate the key, add a new secret version and pin
`_SSH_SECRET_VERSION` while the transition is in flight.

## Concurrency with the REST API

Cloud Build cluster builds and the [GEM REST API](gem-api.md) both use the same
Terraform state, so running both against the same cluster puts them in
contention for a single state lock. You can use either the REST API or the Cloud
Build pipelines, but not simultaneously.

## Related documentation

- [Project Setup](project-setup.md) covers `project-setup.sh` and
  `GEM_AR_LOCATION`.
- [Admin Workstation](admin-workstation.md) covers the SSH key handshake.
- [GEM REST API](gem-api.md) covers the alternative orchestration path.
