# VPC Module
# Creates a Virtual Private Cloud with public subnets across two availability zones
# Cost-optimized configuration without NAT Gateway for lower AWS charges
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "5.0.0"

  name = "genai-vpc"
  cidr = "10.0.0.0/16"

  # Deploy across two availability zones for high availability
  azs            = ["us-west-2a", "us-west-2b"]
  public_subnets = ["10.0.101.0/24", "10.0.102.0/24"]

  # Cost Saving: No NAT Gateway - nodes will use public IPs for internet access
  enable_nat_gateway = false
  single_nat_gateway = false
  
  # Enable DNS resolution for internal service discovery
  enable_dns_hostnames = true
  enable_dns_support   = true
  map_public_ip_on_launch = true
}

# EKS Cluster Module
# Provisions an Amazon EKS cluster for running Kubernetes workloads
# Configured for AI/ML workloads with managed node groups
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 20.0"

  cluster_name    = "genai-cluster"
  cluster_version = "1.29"

  # Allow public access to Kubernetes API server
  cluster_endpoint_public_access = true

  # Link to VPC created above
  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.public_subnets

  # Enable IAM Roles for Service Accounts (IRSA) for fine-grained pod permissions
  enable_irsa = true

  # Essential EKS add-ons for cluster functionality
  cluster_addons = {
    # DNS service for Kubernetes cluster
    coredns = {
      most_recent = true
    }
    # Network proxy for Kubernetes services
    kube-proxy = {
      most_recent = true
    }
    # AWS VPC networking plugin for pod networking
    vpc-cni = {
      most_recent = true
    }
    # EBS CSI driver for persistent volume support
    aws-ebs-csi-driver = {
      most_recent = true
      service_account_role_arn = module.irsa_ebs_csi.iam_role_arn # IAM role for EBS operations
    }
  }

  # Managed node group configuration for compute resources
  eks_managed_node_groups = {
    ai_nodes = {
      # Auto-scaling configuration
      min_size     = 1
      max_size     = 2
      desired_size = 2

      # Cost-effective instance type for AI workloads
      instance_types = ["m7i-flex.large"]
      capacity_type  = "ON_DEMAND"

      # Deploy nodes in public subnets
      subnet_ids = module.vpc.public_subnets
      associate_public_ip_address = true
      
    }
  }

  # Grant cluster creator full admin access
  enable_cluster_creator_admin_permissions = true
}

# IAM Role for EBS CSI Driver
# Creates an IAM role using IRSA to allow the EBS CSI driver to manage EBS volumes
# This enables Kubernetes to create, attach, and delete EBS volumes for persistent storage
module "irsa_ebs_csi" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "~> 5.30"

  role_name             = "ebs-csi"
  attach_ebs_csi_policy = true

  # Configure OIDC provider for service account authentication
  oidc_providers = {
    ex = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = ["kube-system:ebs-csi-controller-sa"]
    }
  }
}