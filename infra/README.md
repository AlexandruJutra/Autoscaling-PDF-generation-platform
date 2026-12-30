# Running on AWS (EKS)

The same manifests as Minikube, on a small EKS cluster with Spot nodes. Everything is created with Terraform and GitHub Actions, and torn down after each session.

## Layout

| Path | What | Applied by |
|---|---|---|
| [terraform/bootstrap](terraform/bootstrap) | S3 bucket for Terraform state, GitHub OIDC provider and the IAM role GitHub Actions assumes | You, locally, **once** |
| [terraform/aws](terraform/aws) | VPC (public subnets, no NAT), EKS cluster, Spot node group (`t3.medium` / `t3a.medium`) | **AWS infrastructure** workflow |
| [terraform/cluster](terraform/cluster) | KEDA, kube-prometheus-stack, `invoicing` namespace, `app-secrets` | **Cluster** workflow |
| [../k8s-invoice-platform/overlays/aws](../k8s-invoice-platform/overlays/aws) | Kustomize overlay: the Minikube manifests with GHCR images | **Cluster** workflow |

## Workflows

| Workflow | Trigger | Does |
|---|---|---|
| [Build images](../.github/workflows/build-images.yml) | Push to `main` under `services/` (PRs build only) | Builds the 4 images and pushes `ghcr.io/<owner>/invoice-<service>:latest` and `:sha-…` |
| [AWS infrastructure](../.github/workflows/infra-aws.yml) | Manual: `plan` / `apply` / `destroy`. PRs: `fmt` + `validate` | Runs the `aws` layer |
| [Cluster](../.github/workflows/deploy-cluster.yml) | Manual: `deploy` / `destroy` | Runs the `cluster` layer, applies the manifests, pulls the latest images and restarts the apps |

## One-time setup

1. **Bootstrap AWS** (needs the AWS CLI logged in with an admin user):
   ```bash
   cd infra/terraform/bootstrap
   terraform init
   terraform apply
   ```
   Its state stays local (`terraform.tfstate`, git-ignored). Keep the file; it only manages the bucket and the role.
   If the account already has a GitHub OIDC provider, add `-var create_github_oidc_provider=false`.

2. **GitHub repository variables** (Settings → Secrets and variables → Actions → Variables):

   | Variable | Value |
   |---|---|
   | `AWS_ROLE_ARN` | bootstrap output `github_actions_role_arn` |
   | `TF_STATE_BUCKET` | bootstrap output `tf_state_bucket` |
   | `AWS_REGION` | bootstrap output `region` (optional, default `us-east-1`) |
   | `CLUSTER_NAME` | Optional, default `invoice-platform` |

   **GitHub repository secret** (Settings → Secrets and variables → Actions → Secrets):

   | Secret | Value |
   |---|---|
   | `EKS_ADMIN_ARNS` | Optional JSON list of your own IAM user/role ARNs for local `kubectl`, e.g. `["arn:aws:iam::123456789012:user/me"]` |

3. **Build the images** once: run **Build images** manually (or push to `main`).

4. **Make the 4 GHCR packages public** (your profile → Packages → each `invoice-*` package → Package settings → Change visibility). New packages are private, and the cluster pulls without credentials.

The CI role can only be assumed by workflows running on `main` of this repository.

## Each session

1. **AWS infrastructure** → `apply` (about 15 min).
2. **Cluster** → `deploy` (about 5 min).
3. Locally:
   ```bash
   aws eks update-kubeconfig --region us-east-1 --name invoice-platform
   sh port-forwards.sh
   curl -X POST "http://localhost:8000/invoices/bulk?count=500&tenant=acme"
   ```
   Grafana login is `admin` and the password from
   `kubectl get secret -n monitoring monitoring-grafana -o jsonpath="{.data.admin-password}" | base64 -d`.
4. **Tear down, in this order:** **Cluster** → `destroy`, then **AWS infrastructure** → `destroy`.

After a code change, the **Build images** workflow pushes new images; run **Cluster** → `deploy` again to restart the apps with them.

## Cost

Roughly **$0.15–0.20/hour** in `us-east-1` with 3 Spot nodes: EKS control plane $0.10/h, Spot `t3.medium` about $0.01–0.02/h each, public IPv4 $0.005/h each. Avoided on purpose: NAT Gateway, load balancers (port-forward instead), CloudWatch control-plane logs, customer-managed KMS keys, and EKS extended support (`upgrade_policy = STANDARD`).

Between sessions only the state bucket remains (cents per month). Set an [AWS Budget](https://console.aws.amazon.com/billing/home#/budgets) alert anyway, in case a `destroy` fails.
