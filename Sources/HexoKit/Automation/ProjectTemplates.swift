import Foundation

public enum ProjectTool: String, Codable, Sendable {
    case terraform, ansible
}

public struct ProjectTemplate: Sendable, Hashable, Identifiable {
    public let id: String
    public let tool: ProjectTool
    public let name: String
    public let summary: String
    public let category: String
    public let symbol: String
    public let parameters: [TemplateParameter]
    public let files: [String: String]

    public init(id: String, tool: ProjectTool, name: String, summary: String, category: String, symbol: String, parameters: [TemplateParameter], files: [String: String]) {
        self.id = id
        self.tool = tool
        self.name = name
        self.summary = summary
        self.category = category
        self.symbol = symbol
        self.parameters = parameters
        self.files = files
    }

    public var defaultValues: [String: String] {
        Dictionary(parameters.map { ($0.key, $0.defaultValue) }, uniquingKeysWith: { first, _ in first })
    }

    public func render(_ values: [String: String]) -> [String: String] {
        let merged = defaultValues.merging(values) { $1 }
        return files.mapValues { TemplateEngine.render($0, values: merged, syntax: .brackets) }
    }
}

public enum ProjectScaffolder {
    public static func write(_ files: [String: String], to directory: URL, overwrite: Bool = false) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [URL] = []
        for (path, content) in files.sorted(by: { $0.key < $1.key }) {
            let url = directory.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path), !overwrite {
                throw KubeError.tool("\(path) already exists in \(directory.lastPathComponent). Choose an empty folder.")
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
            written.append(url)
        }
        return written
    }
}

public struct TerraformModuleSummary: Sendable, Hashable, Identifiable {
    public let id: String
    public let namespace: String
    public let name: String
    public let provider: String
    public let version: String
    public let description: String
    public let downloads: Int
    public let verified: Bool

    public var source: String { "\(namespace)/\(name)/\(provider)" }
}

public struct TerraformModuleInput: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let type: String
    public let description: String
    public let defaultValue: String?
    public let required: Bool
}

public enum TerraformRegistry {
    public static func search(_ query: String, limit: Int = 30) async throws -> [TerraformModuleSummary] {
        var components = URLComponents(string: "https://registry.terraform.io/v1/modules/search")!
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: String(limit))]
        let json = try await fetch(components.url!)
        return (json["modules"]?.array ?? []).map { item in
            TerraformModuleSummary(
                id: item["id"]?.string ?? UUID().uuidString,
                namespace: item["namespace"]?.string ?? "",
                name: item["name"]?.string ?? "",
                provider: item["provider"]?.string ?? "",
                version: item["version"]?.string ?? "",
                description: item["description"]?.string ?? "",
                downloads: item["downloads"]?.int ?? 0,
                verified: item["verified"]?.bool ?? false
            )
        }
        .sorted { $0.downloads > $1.downloads }
    }

    public static func inputs(of module: TerraformModuleSummary) async throws -> [TerraformModuleInput] {
        let json = try await fetch(URL(string: "https://registry.terraform.io/v1/modules/\(module.source)/\(module.version)")!)
        return (json.path("root", "inputs")?.array ?? []).map { input in
            TerraformModuleInput(
                name: input["name"]?.string ?? "",
                type: input["type"]?.string ?? "string",
                description: input["description"]?.string ?? "",
                defaultValue: input["default"]?.string,
                required: input["required"]?.bool ?? false
            )
        }
        .sorted { ($0.required ? 0 : 1, $0.name) < ($1.required ? 0 : 1, $1.name) }
    }

    public static func scaffold(module: TerraformModuleSummary, values: [String: String], inputs: [TerraformModuleInput]) -> [String: String] {
        let assignments = inputs.compactMap { input -> String? in
            guard let raw = values[input.name]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            return "  \(input.name) = \(hclValue(raw, type: input.type))"
        }
        let moduleName = module.name.replacingOccurrences(of: "-", with: "_")
        let main = """
        module "\(moduleName)" {
          source  = "\(module.source)"
          version = "\(module.version)"
        \(assignments.joined(separator: "\n"))
        }
        """
        let outputs = """
        output "\(moduleName)" {
          value     = module.\(moduleName)
          sensitive = true
        }
        """
        return ["main.tf": main + "\n", "outputs.tf": outputs + "\n"]
    }

    static func hclValue(_ raw: String, type: String) -> String {
        if type == "string" {
            if raw.hasPrefix("\"") || raw.hasPrefix("var.") || raw.hasPrefix("local.") { return raw }
            return "\"\(raw.replacingOccurrences(of: "\"", with: "\\\""))\""
        }
        return raw
    }

    private static func fetch(_ url: URL) async throws -> JSONValue {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw KubeError.transport("Terraform Registry request failed")
        }
        return try JSONValue.parse(data)
    }
}

public struct GalaxyItem: Sendable, Hashable, Identifiable {
    public var id: String { "\(kind):\(fullName)" }
    public let kind: String
    public let namespace: String
    public let name: String
    public let version: String
    public let description: String
    public let downloads: Int?

    public var fullName: String { "\(namespace).\(name)" }
}

public enum AnsibleGalaxy {
    public static func search(_ query: String) async throws -> [GalaxyItem] {
        async let collections = searchCollections(query)
        async let roles = searchRoles(query)
        return (try await collections) + (try await roles)
    }

    static func searchCollections(_ query: String) async throws -> [GalaxyItem] {
        var components = URLComponents(string: "https://galaxy.ansible.com/api/v3/plugin/ansible/search/collection-versions/")!
        components.queryItems = [
            URLQueryItem(name: "is_deprecated", value: "false"),
            URLQueryItem(name: "is_highest", value: "true"),
            URLQueryItem(name: "keywords", value: query),
            URLQueryItem(name: "limit", value: "25"),
        ]
        let (data, _) = try await URLSession.shared.data(from: components.url!)
        let json = try JSONValue.parse(data)
        return (json["data"]?.array ?? []).compactMap { item in
            guard let version = item["collection_version"] else { return nil }
            return GalaxyItem(kind: "collection", namespace: version["namespace"]?.string ?? "", name: version["name"]?.string ?? "", version: version["version"]?.string ?? "", description: version["description"]?.string ?? "", downloads: nil)
        }
    }

    static func searchRoles(_ query: String) async throws -> [GalaxyItem] {
        var components = URLComponents(string: "https://galaxy.ansible.com/api/v1/roles/")!
        components.queryItems = [URLQueryItem(name: "search", value: query), URLQueryItem(name: "page_size", value: "25"), URLQueryItem(name: "order_by", value: "-download_count")]
        let (data, _) = try await URLSession.shared.data(from: components.url!)
        let json = try JSONValue.parse(data)
        return (json["results"]?.array ?? []).map { role in
            GalaxyItem(kind: "role", namespace: role["username"]?.string ?? role.path("summary_fields", "namespace", "name")?.string ?? "", name: role["name"]?.string ?? "", version: role.path("summary_fields", "versions")?[0]?["name"]?.string ?? "", description: role["description"]?.string ?? "", downloads: role["download_count"]?.int)
        }
    }

    public static func install(_ item: GalaxyItem, into project: URL) -> AsyncThrowingStream<String, Error> {
        if item.kind == "collection" {
            return Shell.stream("ansible-galaxy", ["collection", "install", item.fullName, "-p", "collections"], directory: project)
        }
        return Shell.stream("ansible-galaxy", ["role", "install", item.fullName, "-p", "roles"], directory: project)
    }
}

public enum ProjectTemplateLibrary {
    public static let all: [ProjectTemplate] = terraform + ansible

    static let kubeParameters = [
        TemplateParameter("kubeconfig", "Kubeconfig path", "~/.kube/config"),
        TemplateParameter("context", "Kube context", "kind-hexonetes-test"),
    ]

    public static let terraform: [ProjectTemplate] = [
        ProjectTemplate(
            id: "tf-k8s-namespace", tool: .terraform, name: "Kubernetes Team Namespace", summary: "Namespace with ResourceQuota, LimitRange and labels using the Kubernetes provider.",
            category: "Kubernetes", symbol: "square.dashed",
            parameters: kubeParameters + [
                TemplateParameter("namespace", "Namespace", "team-a"),
                TemplateParameter("cpu", "CPU quota", "8"),
                TemplateParameter("memory", "Memory quota", "32Gi"),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    kubernetes = {
                      source  = "hashicorp/kubernetes"
                      version = "~> 3.0"
                    }
                  }
                }

                provider "kubernetes" {
                  config_path    = pathexpand(var.kubeconfig)
                  config_context = var.context
                }
                """#,
                "variables.tf": #"""
                variable "kubeconfig" {
                  type    = string
                  default = "[[kubeconfig]]"
                }

                variable "context" {
                  type    = string
                  default = "[[context]]"
                }

                variable "namespace" {
                  type    = string
                  default = "[[namespace]]"
                }
                """#,
                "main.tf": #"""
                resource "kubernetes_namespace_v1" "team" {
                  metadata {
                    name = var.namespace
                    labels = {
                      "app.kubernetes.io/managed-by"       = "terraform"
                      "pod-security.kubernetes.io/enforce" = "baseline"
                    }
                  }
                }

                resource "kubernetes_resource_quota_v1" "compute" {
                  metadata {
                    name      = "compute"
                    namespace = kubernetes_namespace_v1.team.metadata[0].name
                  }
                  spec {
                    hard = {
                      "requests.cpu"    = "[[cpu]]"
                      "requests.memory" = "[[memory]]"
                      "limits.memory"   = "[[memory]]"
                      pods              = "200"
                    }
                  }
                }

                resource "kubernetes_limit_range_v1" "defaults" {
                  metadata {
                    name      = "defaults"
                    namespace = kubernetes_namespace_v1.team.metadata[0].name
                  }
                  spec {
                    limit {
                      type = "Container"
                      default = {
                        cpu    = "500m"
                        memory = "512Mi"
                      }
                      default_request = {
                        cpu    = "100m"
                        memory = "128Mi"
                      }
                    }
                  }
                }

                output "namespace" {
                  value = kubernetes_namespace_v1.team.metadata[0].name
                }
                """#,
            ]
        ),
        ProjectTemplate(
            id: "tf-helm-release", tool: .terraform, name: "Helm Release", summary: "Install any Helm chart (ingress-nginx by default) with the Helm provider 3.x.",
            category: "Kubernetes", symbol: "steeringwheel",
            parameters: kubeParameters + [
                TemplateParameter("release", "Release name", "ingress-nginx"),
                TemplateParameter("repository", "Chart repository", "https://kubernetes.github.io/ingress-nginx"),
                TemplateParameter("chart", "Chart", "ingress-nginx"),
                TemplateParameter("chart_version", "Chart version (blank = latest)", ""),
                TemplateParameter("namespace", "Namespace", "ingress-nginx"),
                TemplateParameter("wait", "Wait for readiness & roll back on failure", "false", kind: .bool, help: "Leave off on clusters without a LoadBalancer (kind, minikube)"),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    helm = {
                      source  = "hashicorp/helm"
                      version = "~> 3.0"
                    }
                  }
                }

                provider "helm" {
                  kubernetes = {
                    config_path    = pathexpand("[[kubeconfig]]")
                    config_context = "[[context]]"
                  }
                }
                """#,
                "main.tf": #"""
                resource "helm_release" "this" {
                  name             = "[[release]]"
                  repository       = "[[repository]]"
                  chart            = "[[chart]]"
                  version          = "[[chart_version]]" == "" ? null : "[[chart_version]]"
                  namespace        = "[[namespace]]"
                  create_namespace = true
                  wait             = [[wait]]
                  atomic           = [[wait]]
                  timeout          = 600

                  values = [file("${path.module}/values.yaml")]
                }

                output "status" {
                  value = helm_release.this.status
                }
                """#,
                "values.yaml": "{}\n",
            ]
        ),
        ProjectTemplate(
            id: "tf-docker-app", tool: .terraform, name: "Local Docker App", summary: "Run an image on your local Docker engine with the Docker provider — great for trying Terraform safely.",
            category: "Local", symbol: "shippingbox.fill",
            parameters: [
                TemplateParameter("image", "Image", "nginx:alpine"),
                TemplateParameter("name", "Container name", "tf-web"),
                TemplateParameter("internal_port", "Container port", "80", kind: .number),
                TemplateParameter("external_port", "Host port", "8088", kind: .number),
                TemplateParameter("docker_host", "Docker host", "unix://\(NSHomeDirectory())/.docker/run/docker.sock"),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    docker = {
                      source  = "kreuzwerker/docker"
                      version = "~> 4.0"
                    }
                  }
                }

                provider "docker" {
                  host = "[[docker_host]]"
                }
                """#,
                "main.tf": #"""
                resource "docker_image" "app" {
                  name         = "[[image]]"
                  keep_locally = true
                }

                resource "docker_container" "app" {
                  name  = "[[name]]"
                  image = docker_image.app.image_id

                  ports {
                    internal = [[internal_port]]
                    external = [[external_port]]
                  }

                  restart = "unless-stopped"
                }

                output "url" {
                  value = "http://localhost:[[external_port]]"
                }
                """#,
            ]
        ),
        ProjectTemplate(
            id: "tf-kind-cluster", tool: .terraform, name: "Local kind Cluster", summary: "Create a multi-node Kubernetes-in-Docker cluster with the kind provider.",
            category: "Local", symbol: "server.rack",
            parameters: [
                TemplateParameter("name", "Cluster name", "tf-kind"),
                TemplateParameter("workers", "Worker nodes", "2", kind: .number),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    kind = {
                      source  = "tehcyx/kind"
                      version = "~> 0.11"
                    }
                  }
                }
                """#,
                "main.tf": #"""
                resource "kind_cluster" "this" {
                  name           = "[[name]]"
                  wait_for_ready = true

                  kind_config {
                    kind        = "Cluster"
                    api_version = "kind.x-k8s.io/v1alpha4"

                    node {
                      role = "control-plane"
                    }

                    dynamic "node" {
                      for_each = range([[workers]])
                      content {
                        role = "worker"
                      }
                    }
                  }
                }

                output "kubeconfig_path" {
                  value = kind_cluster.this.kubeconfig_path
                }

                output "endpoint" {
                  value = kind_cluster.this.endpoint
                }
                """#,
            ]
        ),
        ProjectTemplate(
            id: "tf-aws-s3", tool: .terraform, name: "AWS S3 Bucket (secure)", summary: "Versioned, encrypted, private S3 bucket — e.g. for model artifacts or Terraform state.",
            category: "AWS", symbol: "archivebox",
            parameters: [
                TemplateParameter("region", "Region", "us-east-1"),
                TemplateParameter("bucket", "Bucket name (globally unique)", "hexonetes-models-example"),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    aws = {
                      source  = "hashicorp/aws"
                      version = "~> 6.0"
                    }
                  }
                }

                provider "aws" {
                  region = "[[region]]"
                }
                """#,
                "main.tf": #"""
                resource "aws_s3_bucket" "this" {
                  bucket = "[[bucket]]"
                }

                resource "aws_s3_bucket_versioning" "this" {
                  bucket = aws_s3_bucket.this.id
                  versioning_configuration {
                    status = "Enabled"
                  }
                }

                resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
                  bucket = aws_s3_bucket.this.id
                  rule {
                    apply_server_side_encryption_by_default {
                      sse_algorithm = "aws:kms"
                    }
                  }
                }

                resource "aws_s3_bucket_public_access_block" "this" {
                  bucket                  = aws_s3_bucket.this.id
                  block_public_acls       = true
                  block_public_policy     = true
                  ignore_public_acls      = true
                  restrict_public_buckets = true
                }

                output "bucket_arn" {
                  value = aws_s3_bucket.this.arn
                }
                """#,
            ]
        ),
        ProjectTemplate(
            id: "tf-aws-eks", tool: .terraform, name: "AWS EKS Cluster + VPC", summary: "Production-style EKS using terraform-aws-modules (VPC 6.x, EKS 21.x) with a managed node group.",
            category: "AWS", symbol: "cloud",
            parameters: [
                TemplateParameter("region", "Region", "us-east-1"),
                TemplateParameter("name", "Cluster name", "hexonetes-eks"),
                TemplateParameter("kubernetes_version", "Kubernetes version", "1.34"),
                TemplateParameter("instance_type", "Node instance type", "m7i.large"),
                TemplateParameter("min_size", "Min nodes", "1", kind: .number),
                TemplateParameter("max_size", "Max nodes", "3", kind: .number),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    aws = {
                      source  = "hashicorp/aws"
                      version = "~> 6.0"
                    }
                  }
                }

                provider "aws" {
                  region = "[[region]]"
                }
                """#,
                "main.tf": #"""
                data "aws_availability_zones" "available" {
                  state = "available"
                }

                locals {
                  azs = slice(data.aws_availability_zones.available.names, 0, 3)
                }

                module "vpc" {
                  source  = "terraform-aws-modules/vpc/aws"
                  version = "~> 6.0"

                  name            = "[[name]]-vpc"
                  cidr            = "10.0.0.0/16"
                  azs             = local.azs
                  private_subnets = ["10.0.1.0/24", "10.0.2.0/24", "10.0.3.0/24"]
                  public_subnets  = ["10.0.101.0/24", "10.0.102.0/24", "10.0.103.0/24"]

                  enable_nat_gateway = true
                  single_nat_gateway = true

                  public_subnet_tags = {
                    "kubernetes.io/role/elb" = 1
                  }
                  private_subnet_tags = {
                    "kubernetes.io/role/internal-elb" = 1
                  }
                }

                module "eks" {
                  source  = "terraform-aws-modules/eks/aws"
                  version = "~> 21.0"

                  name                                     = "[[name]]"
                  kubernetes_version                       = "[[kubernetes_version]]"
                  endpoint_public_access                   = true
                  enable_cluster_creator_admin_permissions = true

                  vpc_id     = module.vpc.vpc_id
                  subnet_ids = module.vpc.private_subnets

                  addons = {
                    coredns = {}
                    kube-proxy = {}
                    vpc-cni = {
                      before_compute = true
                    }
                    eks-pod-identity-agent = {
                      before_compute = true
                    }
                  }

                  eks_managed_node_groups = {
                    default = {
                      instance_types = ["[[instance_type]]"]
                      min_size       = [[min_size]]
                      max_size       = [[max_size]]
                      desired_size   = [[min_size]]
                    }
                  }
                }

                output "cluster_name" {
                  value = module.eks.cluster_name
                }

                output "update_kubeconfig" {
                  value = "aws eks update-kubeconfig --region [[region]] --name ${module.eks.cluster_name}"
                }
                """#,
            ]
        ),
        ProjectTemplate(
            id: "tf-aws-gpu-vm", tool: .terraform, name: "AWS GPU VM", summary: "EC2 GPU instance on the latest AWS Deep Learning Base AMI with SSH access.",
            category: "AWS", symbol: "cpu",
            parameters: [
                TemplateParameter("region", "Region", "us-east-1"),
                TemplateParameter("name", "Name", "gpu-box"),
                TemplateParameter("instance_type", "Instance type", "g5.xlarge"),
                TemplateParameter("key_name", "EC2 key pair name", "my-key"),
                TemplateParameter("ssh_cidr", "SSH allowed CIDR", "0.0.0.0/0"),
                TemplateParameter("disk_gb", "Root disk (GB)", "200", kind: .number),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    aws = {
                      source  = "hashicorp/aws"
                      version = "~> 6.0"
                    }
                  }
                }

                provider "aws" {
                  region = "[[region]]"
                }
                """#,
                "main.tf": #"""
                data "aws_ami" "dlami" {
                  most_recent = true
                  owners      = ["amazon"]

                  filter {
                    name   = "name"
                    values = ["Deep Learning Base OSS Nvidia Driver GPU AMI (Ubuntu 22.04)*"]
                  }

                  filter {
                    name   = "architecture"
                    values = ["x86_64"]
                  }
                }

                resource "aws_security_group" "ssh" {
                  name_prefix = "[[name]]-ssh-"

                  ingress {
                    from_port   = 22
                    to_port     = 22
                    protocol    = "tcp"
                    cidr_blocks = ["[[ssh_cidr]]"]
                  }

                  egress {
                    from_port   = 0
                    to_port     = 0
                    protocol    = "-1"
                    cidr_blocks = ["0.0.0.0/0"]
                  }
                }

                resource "aws_instance" "gpu" {
                  ami                    = data.aws_ami.dlami.id
                  instance_type          = "[[instance_type]]"
                  key_name               = "[[key_name]]"
                  vpc_security_group_ids = [aws_security_group.ssh.id]

                  root_block_device {
                    volume_size = [[disk_gb]]
                    volume_type = "gp3"
                  }

                  tags = {
                    Name = "[[name]]"
                  }
                }

                output "public_ip" {
                  value = aws_instance.gpu.public_ip
                }

                output "ssh" {
                  value = "ssh ubuntu@${aws_instance.gpu.public_ip}"
                }
                """#,
            ]
        ),
        ProjectTemplate(
            id: "tf-gcp-gke", tool: .terraform, name: "Google GKE Cluster", summary: "GKE Standard cluster with a separately managed autoscaling node pool.",
            category: "Google Cloud", symbol: "cloud.fill",
            parameters: [
                TemplateParameter("project", "GCP project ID", "my-project"),
                TemplateParameter("region", "Region", "us-central1"),
                TemplateParameter("name", "Cluster name", "hexonetes-gke"),
                TemplateParameter("machine_type", "Machine type", "e2-standard-4"),
                TemplateParameter("max_nodes", "Max nodes per zone", "3", kind: .number),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    google = {
                      source  = "hashicorp/google"
                      version = "~> 8.0"
                    }
                  }
                }

                provider "google" {
                  project = "[[project]]"
                  region  = "[[region]]"
                }
                """#,
                "main.tf": #"""
                resource "google_container_cluster" "this" {
                  name                     = "[[name]]"
                  location                 = "[[region]]"
                  remove_default_node_pool = true
                  initial_node_count       = 1
                  deletion_protection      = false

                  release_channel {
                    channel = "REGULAR"
                  }
                }

                resource "google_container_node_pool" "default" {
                  name     = "default"
                  cluster  = google_container_cluster.this.id
                  location = "[[region]]"

                  autoscaling {
                    min_node_count = 1
                    max_node_count = [[max_nodes]]
                  }

                  node_config {
                    machine_type = "[[machine_type]]"
                    oauth_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
                  }
                }

                output "get_credentials" {
                  value = "gcloud container clusters get-credentials [[name]] --region [[region]] --project [[project]]"
                }
                """#,
            ]
        ),
        ProjectTemplate(
            id: "tf-azure-aks", tool: .terraform, name: "Azure AKS Cluster", summary: "Resource group plus an AKS cluster with a system-assigned identity.",
            category: "Azure", symbol: "cloud.sun",
            parameters: [
                TemplateParameter("subscription_id", "Subscription ID", "00000000-0000-0000-0000-000000000000"),
                TemplateParameter("location", "Location", "westeurope"),
                TemplateParameter("name", "Cluster name", "hexonetes-aks"),
                TemplateParameter("vm_size", "Node VM size", "Standard_D4s_v5"),
                TemplateParameter("node_count", "Node count", "2", kind: .number),
            ],
            files: [
                "versions.tf": #"""
                terraform {
                  required_version = ">= 1.6"
                  required_providers {
                    azurerm = {
                      source  = "hashicorp/azurerm"
                      version = "~> 5.0"
                    }
                  }
                }

                provider "azurerm" {
                  features {}
                  subscription_id = "[[subscription_id]]"
                }
                """#,
                "main.tf": #"""
                resource "azurerm_resource_group" "this" {
                  name     = "[[name]]-rg"
                  location = "[[location]]"
                }

                resource "azurerm_kubernetes_cluster" "this" {
                  name                = "[[name]]"
                  location            = azurerm_resource_group.this.location
                  resource_group_name = azurerm_resource_group.this.name
                  dns_prefix          = "[[name]]"

                  default_node_pool {
                    name       = "system"
                    node_count = [[node_count]]
                    vm_size    = "[[vm_size]]"
                  }

                  node_provisioning_profile {
                    mode               = "Manual"
                    default_node_pools = "Auto"
                  }

                  identity {
                    type = "SystemAssigned"
                  }
                }

                output "get_credentials" {
                  value = "az aks get-credentials --resource-group ${azurerm_resource_group.this.name} --name ${azurerm_kubernetes_cluster.this.name}"
                }
                """#,
            ]
        ),
    ]

    static let ansibleConfig = #"""
    [defaults]
    inventory = inventory.ini
    host_key_checking = False
    interpreter_python = auto_silent
    retry_files_enabled = False
    roles_path = roles
    collections_path = collections

    [ssh_connection]
    pipelining = True
    """#

    static let inventory = #"""
    [[[group]]]
    [[hosts]]
    """#

    static let targetParameters = [
        TemplateParameter("group", "Inventory group", "servers"),
        TemplateParameter("hosts", "Hosts (one per line, inventory syntax)", "server-1 ansible_host=10.0.0.10 ansible_user=ubuntu", kind: .multiline),
    ]

    public static let ansible: [ProjectTemplate] = [
        ProjectTemplate(
            id: "ans-docker", tool: .ansible, name: "Install Docker Engine", summary: "Docker CE from the official apt repository, plus the compose plugin; adds a user to the docker group.",
            category: "Containers", symbol: "shippingbox.fill",
            parameters: targetParameters + [TemplateParameter("docker_user", "User to add to docker group", "ubuntu")],
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: Install Docker Engine
                  hosts: [[group]]
                  become: true
                  tasks:
                    - name: Install prerequisites
                      ansible.builtin.apt:
                        name: [ca-certificates, curl]
                        state: present
                        update_cache: true

                    - name: Create keyrings directory
                      ansible.builtin.file:
                        path: /etc/apt/keyrings
                        state: directory
                        mode: "0755"

                    - name: Add Docker GPG key
                      ansible.builtin.get_url:
                        url: "https://download.docker.com/linux/{{ ansible_distribution | lower }}/gpg"
                        dest: /etc/apt/keyrings/docker.asc
                        mode: "0644"

                    - name: Add Docker repository
                      ansible.builtin.apt_repository:
                        repo: "deb [arch={{ 'arm64' if ansible_architecture == 'aarch64' else 'amd64' }} signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/{{ ansible_distribution | lower }} {{ ansible_distribution_release }} stable"
                        filename: docker
                        state: present

                    - name: Install Docker packages
                      ansible.builtin.apt:
                        name: [docker-ce, docker-ce-cli, containerd.io, docker-buildx-plugin, docker-compose-plugin]
                        state: present
                        update_cache: true

                    - name: Enable Docker
                      ansible.builtin.service:
                        name: docker
                        state: started
                        enabled: true

                    - name: Add user to docker group
                      ansible.builtin.user:
                        name: "[[docker_user]]"
                        groups: docker
                        append: true
                """#,
            ]
        ),
        ProjectTemplate(
            id: "ans-k8s-node", tool: .ansible, name: "Kubernetes Node Prep (kubeadm)", summary: "Swap off, kernel modules, sysctl, containerd with systemd cgroups, and kubeadm/kubelet/kubectl from pkgs.k8s.io.",
            category: "Kubernetes", symbol: "server.rack",
            parameters: targetParameters + [TemplateParameter("k8s_minor", "Kubernetes minor version", "v1.34")],
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: Prepare Kubernetes nodes
                  hosts: [[group]]
                  become: true
                  vars:
                    k8s_minor: "[[k8s_minor]]"
                  tasks:
                    - name: Disable swap now
                      ansible.builtin.command: swapoff -a
                      changed_when: false

                    - name: Disable swap in fstab
                      ansible.builtin.replace:
                        path: /etc/fstab
                        regexp: '^([^#].*\sswap\s.*)$'
                        replace: '# \1'

                    - name: Load kernel modules at boot
                      ansible.builtin.copy:
                        dest: /etc/modules-load.d/k8s.conf
                        content: |
                          overlay
                          br_netfilter
                        mode: "0644"

                    - name: Load kernel modules now
                      community.general.modprobe:
                        name: "{{ item }}"
                        state: present
                      loop: [overlay, br_netfilter]

                    - name: Kubernetes sysctl settings
                      ansible.posix.sysctl:
                        name: "{{ item }}"
                        value: "1"
                        sysctl_file: /etc/sysctl.d/k8s.conf
                        reload: true
                      loop:
                        - net.bridge.bridge-nf-call-iptables
                        - net.bridge.bridge-nf-call-ip6tables
                        - net.ipv4.ip_forward

                    - name: Install containerd and prerequisites
                      ansible.builtin.apt:
                        name: [containerd, apt-transport-https, ca-certificates, curl, gpg]
                        state: present
                        update_cache: true

                    - name: Generate default containerd config
                      ansible.builtin.shell: containerd config default > /etc/containerd/config.toml
                      args:
                        creates: /etc/containerd/config.toml

                    - name: Use systemd cgroup driver
                      ansible.builtin.replace:
                        path: /etc/containerd/config.toml
                        regexp: 'SystemdCgroup = false'
                        replace: 'SystemdCgroup = true'
                      notify: Restart containerd

                    - name: Create keyrings directory
                      ansible.builtin.file:
                        path: /etc/apt/keyrings
                        state: directory
                        mode: "0755"

                    - name: Add Kubernetes apt key
                      ansible.builtin.get_url:
                        url: "https://pkgs.k8s.io/core:/stable:/{{ k8s_minor }}/deb/Release.key"
                        dest: /etc/apt/keyrings/kubernetes-apt-keyring.asc
                        mode: "0644"

                    - name: Add Kubernetes apt repository
                      ansible.builtin.apt_repository:
                        repo: "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.asc] https://pkgs.k8s.io/core:/stable:/{{ k8s_minor }}/deb/ /"
                        filename: kubernetes
                        state: present

                    - name: Install kubeadm, kubelet and kubectl
                      ansible.builtin.apt:
                        name: [kubelet, kubeadm, kubectl]
                        state: present
                        update_cache: true

                    - name: Hold Kubernetes packages
                      ansible.builtin.dpkg_selections:
                        name: "{{ item }}"
                        selection: hold
                      loop: [kubelet, kubeadm, kubectl]

                    - name: Enable kubelet
                      ansible.builtin.service:
                        name: kubelet
                        enabled: true

                  handlers:
                    - name: Restart containerd
                      ansible.builtin.service:
                        name: containerd
                        state: restarted
                """#,
            ]
        ),
        ProjectTemplate(
            id: "ans-nvidia", tool: .ansible, name: "NVIDIA Driver + Container Toolkit", summary: "Installs the recommended NVIDIA driver and nvidia-container-toolkit, and configures Docker/containerd.",
            category: "GPU / MLOps", symbol: "cpu",
            parameters: targetParameters + [TemplateParameter("runtime", "Container runtime", "containerd", kind: .choice, options: ["containerd", "docker"])],
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: NVIDIA GPU nodes
                  hosts: [[group]]
                  become: true
                  vars:
                    container_runtime: "[[runtime]]"
                  tasks:
                    - name: Install ubuntu-drivers tooling
                      ansible.builtin.apt:
                        name: [ubuntu-drivers-common, curl, gpg]
                        state: present
                        update_cache: true

                    - name: Install recommended NVIDIA driver
                      ansible.builtin.command: ubuntu-drivers install
                      register: driver_install
                      changed_when: "'All the available drivers are already installed' not in driver_install.stdout"

                    - name: Add NVIDIA container toolkit key
                      ansible.builtin.shell: |
                        curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
                      args:
                        creates: /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg

                    - name: Add NVIDIA container toolkit repository
                      ansible.builtin.shell: |
                        curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' > /etc/apt/sources.list.d/nvidia-container-toolkit.list
                      args:
                        creates: /etc/apt/sources.list.d/nvidia-container-toolkit.list

                    - name: Install nvidia-container-toolkit
                      ansible.builtin.apt:
                        name: nvidia-container-toolkit
                        state: present
                        update_cache: true

                    - name: Configure container runtime for NVIDIA
                      ansible.builtin.command: "nvidia-ctk runtime configure --runtime={{ container_runtime }}"
                      changed_when: true
                      notify: Restart runtime

                    - name: Reboot if a new driver was installed
                      ansible.builtin.reboot:
                        reboot_timeout: 900
                      when: driver_install.changed

                  handlers:
                    - name: Restart runtime
                      ansible.builtin.service:
                        name: "{{ container_runtime }}"
                        state: restarted
                """#,
            ]
        ),
        ProjectTemplate(
            id: "ans-hardening", tool: .ansible, name: "Baseline Server Hardening", summary: "Unattended upgrades, UFW (SSH allowed), fail2ban and key-only SSH.",
            category: "Security", symbol: "lock.shield",
            parameters: targetParameters,
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: Baseline hardening
                  hosts: [[group]]
                  become: true
                  tasks:
                    - name: Install security packages
                      ansible.builtin.apt:
                        name: [unattended-upgrades, ufw, fail2ban]
                        state: present
                        update_cache: true

                    - name: Enable unattended upgrades
                      ansible.builtin.copy:
                        dest: /etc/apt/apt.conf.d/20auto-upgrades
                        content: |
                          APT::Periodic::Update-Package-Lists "1";
                          APT::Periodic::Unattended-Upgrade "1";
                        mode: "0644"

                    - name: Allow SSH through UFW
                      community.general.ufw:
                        rule: allow
                        name: OpenSSH

                    - name: Enable UFW with deny-by-default
                      community.general.ufw:
                        state: enabled
                        policy: deny

                    - name: Enable fail2ban
                      ansible.builtin.service:
                        name: fail2ban
                        state: started
                        enabled: true

                    - name: Disable SSH password authentication
                      ansible.builtin.lineinfile:
                        path: /etc/ssh/sshd_config
                        regexp: '^#?PasswordAuthentication'
                        line: PasswordAuthentication no
                        validate: /usr/sbin/sshd -t -f %s
                      notify: Restart ssh

                  handlers:
                    - name: Restart ssh
                      ansible.builtin.service:
                        name: ssh
                        state: restarted
                """#,
            ]
        ),
        ProjectTemplate(
            id: "ans-users", tool: .ansible, name: "Users & SSH Keys", summary: "Create an admin user with sudo and an authorized SSH key.",
            category: "Access", symbol: "person.badge.key",
            parameters: targetParameters + [
                TemplateParameter("username", "Username", "deploy"),
                TemplateParameter("public_key", "SSH public key", "ssh-ed25519 AAAA... you@mac"),
                TemplateParameter("sudo", "Passwordless sudo", "true", kind: .bool),
            ],
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: Manage users
                  hosts: [[group]]
                  become: true
                  tasks:
                    - name: Create user
                      ansible.builtin.user:
                        name: "[[username]]"
                        shell: /bin/bash
                        create_home: true

                    - name: Authorize SSH key
                      ansible.posix.authorized_key:
                        user: "[[username]]"
                        key: "[[public_key]]"
                        state: present
                [[#if sudo]]
                    - name: Passwordless sudo
                      ansible.builtin.copy:
                        dest: "/etc/sudoers.d/[[username]]"
                        content: "[[username]] ALL=(ALL) NOPASSWD:ALL\n"
                        mode: "0440"
                        validate: /usr/sbin/visudo -cf %s
                [[/if]]
                """#,
            ]
        ),
        ProjectTemplate(
            id: "ans-node-exporter", tool: .ansible, name: "Prometheus Node Exporter", summary: "Installs node_exporter as a systemd service on :9100.",
            category: "Monitoring", symbol: "waveform.path.ecg",
            parameters: targetParameters + [TemplateParameter("version", "node_exporter version", "1.9.1")],
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: Install node_exporter
                  hosts: [[group]]
                  become: true
                  vars:
                    node_exporter_version: "[[version]]"
                    node_exporter_arch: "{{ 'arm64' if ansible_architecture == 'aarch64' else 'amd64' }}"
                  tasks:
                    - name: Create system user
                      ansible.builtin.user:
                        name: node_exporter
                        system: true
                        shell: /usr/sbin/nologin
                        create_home: false

                    - name: Download and unpack node_exporter
                      ansible.builtin.unarchive:
                        src: "https://github.com/prometheus/node_exporter/releases/download/v{{ node_exporter_version }}/node_exporter-{{ node_exporter_version }}.linux-{{ node_exporter_arch }}.tar.gz"
                        dest: /opt
                        remote_src: true
                        creates: "/opt/node_exporter-{{ node_exporter_version }}.linux-{{ node_exporter_arch }}/node_exporter"

                    - name: Install binary
                      ansible.builtin.copy:
                        src: "/opt/node_exporter-{{ node_exporter_version }}.linux-{{ node_exporter_arch }}/node_exporter"
                        dest: /usr/local/bin/node_exporter
                        remote_src: true
                        mode: "0755"
                      notify: Restart node_exporter

                    - name: Install systemd unit
                      ansible.builtin.copy:
                        dest: /etc/systemd/system/node_exporter.service
                        content: |
                          [Unit]
                          Description=Prometheus node exporter
                          After=network-online.target

                          [Service]
                          User=node_exporter
                          ExecStart=/usr/local/bin/node_exporter
                          Restart=on-failure

                          [Install]
                          WantedBy=multi-user.target
                        mode: "0644"
                      notify: Restart node_exporter

                    - name: Enable node_exporter
                      ansible.builtin.systemd:
                        name: node_exporter
                        enabled: true
                        state: started
                        daemon_reload: true

                  handlers:
                    - name: Restart node_exporter
                      ansible.builtin.systemd:
                        name: node_exporter
                        state: restarted
                        daemon_reload: true
                """#,
            ]
        ),
        ProjectTemplate(
            id: "ans-k3s", tool: .ansible, name: "Single-node k3s", summary: "Installs k3s and fetches a ready-to-use kubeconfig into this project.",
            category: "Kubernetes", symbol: "bolt.horizontal",
            parameters: targetParameters + [TemplateParameter("k3s_version", "k3s version (blank = stable)", "")],
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: Install k3s
                  hosts: [[group]]
                  become: true
                  vars:
                    k3s_version: "[[k3s_version]]"
                  tasks:
                    - name: Download installer
                      ansible.builtin.get_url:
                        url: https://get.k3s.io
                        dest: /tmp/k3s-install.sh
                        mode: "0755"

                    - name: Run installer
                      ansible.builtin.command: /tmp/k3s-install.sh
                      environment:
                        INSTALL_K3S_VERSION: "{{ k3s_version }}"
                        INSTALL_K3S_EXEC: "--write-kubeconfig-mode 644 --tls-san {{ ansible_host | default(inventory_hostname) }}"
                      args:
                        creates: /usr/local/bin/k3s

                    - name: Read kubeconfig
                      ansible.builtin.slurp:
                        src: /etc/rancher/k3s/k3s.yaml
                      register: kubeconfig

                    - name: Save kubeconfig locally
                      ansible.builtin.copy:
                        content: "{{ kubeconfig.content | b64decode | replace('127.0.0.1', ansible_host | default(inventory_hostname)) }}"
                        dest: "{{ playbook_dir }}/{{ inventory_hostname }}.kubeconfig.yaml"
                        mode: "0600"
                      delegate_to: localhost
                      become: false
                """#,
            ]
        ),
        ProjectTemplate(
            id: "ans-update", tool: .ansible, name: "Patch & Reboot", summary: "Upgrade all packages and reboot only when the OS requires it, one host at a time.",
            category: "Operations", symbol: "arrow.triangle.2.circlepath",
            parameters: targetParameters,
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: Patch servers
                  hosts: [[group]]
                  become: true
                  serial: 1
                  tasks:
                    - name: Upgrade packages
                      ansible.builtin.apt:
                        upgrade: dist
                        update_cache: true
                        autoremove: true

                    - name: Check if reboot is required
                      ansible.builtin.stat:
                        path: /var/run/reboot-required
                      register: reboot_required

                    - name: Reboot
                      ansible.builtin.reboot:
                        reboot_timeout: 600
                      when: reboot_required.stat.exists
                """#,
            ]
        ),
        ProjectTemplate(
            id: "ans-facts", tool: .ansible, name: "Fleet Inventory Report", summary: "Gathers OS, CPU, memory and disk facts from every host and prints a summary.",
            category: "Operations", symbol: "list.bullet.rectangle",
            parameters: targetParameters,
            files: [
                "ansible.cfg": ansibleConfig,
                "inventory.ini": inventory,
                "site.yml": #"""
                - name: Fleet report
                  hosts: [[group]]
                  gather_facts: true
                  tasks:
                    - name: Summary
                      ansible.builtin.debug:
                        msg: "{{ inventory_hostname }} | {{ ansible_distribution }} {{ ansible_distribution_version }} | {{ ansible_architecture }} | {{ ansible_processor_vcpus }} vCPU | {{ (ansible_memtotal_mb / 1024) | round(1) }} GiB RAM | / {{ ((ansible_mounts | selectattr('mount', 'equalto', '/') | first).size_available / 1073741824) | round(1) }} GiB free"
                """#,
            ]
        ),
    ]
}
