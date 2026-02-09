# NeuralNodes — Self-Hosted AI on Kubernetes

A cost-optimized, self-hosted AI platform running multiple [Ollama](https://ollama.com/) LLM instances behind an [Open WebUI](https://github.com/open-webui/open-webui) frontend, deployed on AWS EKS.

## Architecture

```
┌──────────────────────────────────────────────────────────┐
│                      AWS Cloud (us-west-2)               │
│  ┌────────────────────────────────────────────────────┐  │
│  │                 VPC: genai-vpc (10.0.0.0/16)       │  │
│  │  ┌──────────────────┐  ┌──────────────────┐       │  │
│  │  │   Public Subnet  │  │   Public Subnet  │       │  │
│  │  │   10.0.101.0/24  │  │   10.0.102.0/24  │       │  │
│  │  │   (us-west-2a)   │  │   (us-west-2b)   │       │  │
│  │  └──────────────────┘  └──────────────────┘       │  │
│  │                                                    │  │
│  │  ┌──────────────────────────────────────────────┐  │  │
│  │  │           EKS: genai-cluster (v1.29)         │  │  │
│  │  │                                              │  │  │
│  │  │  ┌──────────┐ ┌──────────┐ ┌──────────────┐ │  │  │
│  │  │  │  Node 1  │ │  Node 2  │ │  Open WebUI  │ │  │  │
│  │  │  │  Ollama  │ │  Ollama  │ │  (Frontend)  │ │  │  │
│  │  │  │  Coder   │ │  Writer  │ │  LoadBalancer│ │  │  │
│  │  │  └──────────┘ └──────────┘ └──────────────┘ │  │  │
│  │  └──────────────────────────────────────────────┘  │  │
│  └────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────┘
```

## Project Structure

```
.
├── .devcontainer/              # Dev container config (VS Code remote dev)
│   ├── Dockerfile              # Ubuntu 22.04 with Terraform, AWS CLI, Helm, kubectl
│   └── devcontainer.json       # VS Code extensions and settings
├── infrastructure/             # Terraform IaC
│   ├── providers.tf            # AWS provider and S3 backend config
│   └── main.tf                 # VPC, EKS cluster, and IAM roles
├── kubernetes/
│   └── values/                 # Helm values files
│       ├── ollama-coder.yaml   # Ollama instance for coding tasks
│       ├── ollama-writer.yaml  # Ollama instance for writing tasks
│       └── webui-values.yaml   # Open WebUI frontend
└── README.md
```

## Prerequisites

- An AWS account with IAM permissions for EKS, VPC, IAM, EC2, S3, and DynamoDB
- [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html)
- [Terraform](https://developer.hashicorp.com/terraform/downloads)
- [kubectl](https://kubernetes.io/docs/tasks/tools/)
- [Helm](https://helm.sh/docs/intro/install/)

> **Tip:** If you open this project in VS Code with the Dev Container extension, all tools are pre-installed via the `.devcontainer/Dockerfile`.

---

## Setup Guide

### 1. Configure AWS Credentials

```bash
aws configure
```

Enter your AWS Access Key, Secret Key, default region (`us-west-2`), and output format (`json`).

### 2. Create the Terraform State Backend

Terraform stores its state in an S3 bucket with DynamoDB locking. Create these resources before running Terraform:

```bash
# Create the S3 bucket for state storage
aws s3api create-bucket \
  --bucket my-genai-terraform-state-2026 \
  --region us-west-2 \
  --create-bucket-configuration LocationConstraint=us-west-2

# Enable versioning on the bucket
aws s3api put-bucket-versioning \
  --bucket my-genai-terraform-state-2026 \
  --versioning-configuration Status=Enabled

# Create the DynamoDB table for state locking
aws dynamodb create-table \
  --table-name terraform-locks \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region us-west-2
```

### 3. Provision Infrastructure with Terraform

```bash
cd infrastructure

# Initialize Terraform (downloads providers and modules)
terraform init

# Preview the infrastructure changes
terraform plan

# Apply the infrastructure (creates VPC, EKS cluster, IAM roles)
# This takes ~15-20 minutes
terraform apply
```

Type `yes` when prompted to confirm.

### 4. Connect kubectl to the EKS Cluster

```bash
aws eks update-kubeconfig --name genai-cluster --region us-west-2
```

Verify the connection:

```bash
kubectl get nodes
```

You should see 2 nodes in a `Ready` state.

### 5. Add Helm Repositories

```bash
# Add the Ollama Helm chart repository
helm repo add ollama-helm https://otwld.github.io/ollama-helm/

# Add the Open WebUI Helm chart repository
helm repo add open-webui https://helm.openwebui.com/

# Update repos to fetch latest chart versions
helm repo update
```

### 6. Deploy Ollama Instances

Deploy both Ollama instances — one for coding tasks, one for writing tasks:

```bash
cd kubernetes/values

# Deploy the Coder instance (Node 1)
helm install coder ollama-helm/ollama -f ollama-coder.yaml

# Deploy the Writer instance (Node 2)
helm install ollama-writer ollama-helm/ollama -f ollama-writer.yaml
```

Verify both pods are running:

```bash
kubectl get pods
```

### 7. Load AI Models into Each Instance

```bash
# Load a coding model into the Coder instance
kubectl exec -it deployment/ollama-coder -- ollama pull qwen2.5-coder:1.5b

# Load a writing model into the Writer instance
kubectl exec -it deployment/ollama-writer -- ollama pull llama3.2:1b
```

> **Note:** You can substitute any [Ollama-compatible model](https://ollama.com/library). Smaller models are recommended for `m7i-flex.large` instances.

### 8. Deploy Open WebUI

```bash
helm install frontend open-webui/open-webui -f kubernetes/values/webui-values.yaml
```

### 9. Access the Web Interface

Get the external URL:

```bash
kubectl get svc frontend-open-webui
```

Copy the `EXTERNAL-IP` value and open it in your browser. It may take a few minutes for the LoadBalancer to provision.

### 10. Set Up the Web Interface

1. Open the `EXTERNAL-IP` URL in your browser
2. **Create an admin account** — the first user to sign up becomes the admin
3. **Add the Writer connection:**
   - Go to **Settings** → **Connections** → **Ollama API**
   - Click **+** to add a new connection
   - Enter URL: `http://ollama-writer:80`
   - Make sure the connection type is **local**
   - Save
4. Both models will now appear in the model dropdown
5. If the coder model doesnt appear, do the same steps 1-4 but with the url `http://ollama-coder:80`

---

## Upgrading Deployments

After modifying any values file, apply changes with `helm upgrade`:

```bash
helm upgrade coder ollama-helm/ollama -f kubernetes/values/ollama-coder.yaml
helm upgrade ollama-writer ollama-helm/ollama -f kubernetes/values/ollama-writer.yaml
helm upgrade frontend open-webui/open-webui -f kubernetes/values/webui-values.yaml
```

## Useful Commands

```bash
# Check cluster status
kubectl get nodes
kubectl get pods
kubectl get svc

# View logs for a pod
kubectl logs deployment/ollama-coder
kubectl logs deployment/ollama-writer

# Check Helm releases
helm list

# Check storage
kubectl get pvc
kubectl get storageclass
```

## Teardown

To destroy all resources and stop AWS charges:

```bash
# 1. Remove Helm releases
helm uninstall coder
helm uninstall ollama-writer
helm uninstall frontend

# 2. Delete persistent volume claims
kubectl delete pvc --all

# 3. Destroy infrastructure
cd infrastructure
terraform destroy
```

Type `yes` when prompted to confirm.

## Cost Considerations

This setup is optimized for cost:

- **No NAT Gateway** — saves ~$32/month per gateway
- **Public subnets only** — nodes get public IPs directly
- **ON_DEMAND `m7i-flex.large` instances** — cost-effective compute for AI workloads
- **2-node cluster** — minimum footprint for running dual LLM instances

> **Estimated cost:** ~$150-200/month depending on usage and data transfer. Remember to `terraform destroy` when not in use.

## Stopping & Restarting (Save Money)

You can tear down the cluster when you're not using it and bring it back up easily.

### What `terraform destroy` removes

| Resource                  | Destroyed? | Monthly Cost |
|---------------------------|:----------:|--------------|
| EKS cluster               | ✅         | ~$73         |
| EC2 instances (2 nodes)   | ✅         | ~$60-90      |
| Load Balancer (WebUI)     | ✅         | ~$16         |
| EBS volumes (model storage)| ✅        | ~$6          |
| VPC & networking           | ✅        | $0           |
| IAM roles                  | ✅        | $0           |

### What stays (almost free)

| Resource                              | Monthly Cost |
|---------------------------------------|--------------|
| S3 bucket (Terraform state)           | ~$0.01       |
| DynamoDB table (Terraform locks)      | ~$0.01       |

### ⚠️ What you lose

EBS volumes are deleted with the cluster, so **all data is lost**:
- Downloaded AI models (must re-pull after restarting)
- Chat history in Open WebUI
- Any saved settings

### Restarting after a destroy

The full platform can be rebuilt in ~20-25 minutes:

```bash
# 1. Recreate infrastructure (~15-20 min)
cd infrastructure
terraform apply

# 2. Reconnect kubectl to the new cluster
aws eks update-kubeconfig --name genai-cluster --region us-west-2

# 3. Redeploy all services
cd ../kubernetes/values
helm install coder ollama-helm/ollama -f ollama-coder.yaml
helm install ollama-writer ollama-helm/ollama -f ollama-writer.yaml
helm install frontend open-webui/open-webui -f webui-values.yaml

# 4. Re-pull AI models
kubectl exec -it deployment/ollama-coder -- ollama pull qwen2.5-coder:1.5b
kubectl exec -it deployment/ollama-writer -- ollama pull llama3.2:1b
```

## License

MIT
