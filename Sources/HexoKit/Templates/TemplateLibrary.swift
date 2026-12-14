import Foundation

public enum TemplateLibrary {
    static let name = TemplateParameter("name", "Name", "my-app")
    static let namespace = TemplateParameter("namespace", "Namespace", "default")

    public static let builtIn: [KubeTemplate] = workloads + networking + config + security + mlops + operations

    static let workloads: [KubeTemplate] = [
        KubeTemplate(
            id: "web-app", name: "Web App (Deployment + Service)", summary: "Stateless HTTP service with probes, resources and a ClusterIP service.",
            category: .workloads, symbol: "globe", tags: ["deployment", "service"],
            parameters: [
                name, namespace,
                TemplateParameter("image", "Image", "nginx:1.29-alpine"),
                TemplateParameter("replicas", "Replicas", "2", kind: .number),
                TemplateParameter("port", "Container Port", "80", kind: .number),
                TemplateParameter("cpu", "CPU Request", "100m"),
                TemplateParameter("memory", "Memory Request", "128Mi"),
                TemplateParameter("cpu_limit", "CPU Limit", "500m"),
                TemplateParameter("memory_limit", "Memory Limit", "256Mi"),
                TemplateParameter("health_path", "Health Path", "/"),
                TemplateParameter("service_type", "Service Type", "ClusterIP", kind: .choice, options: ["ClusterIP", "NodePort", "LoadBalancer"]),
            ],
            body: #"""
            apiVersion: apps/v1
            kind: Deployment
            metadata:
              name: {{name}}
              namespace: {{namespace}}
              labels:
                app.kubernetes.io/name: {{name}}
                app.kubernetes.io/managed-by: hexonetes
            spec:
              replicas: {{replicas}}
              revisionHistoryLimit: 5
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
              strategy:
                type: RollingUpdate
                rollingUpdate:
                  maxSurge: 25%
                  maxUnavailable: 0
              template:
                metadata:
                  labels:
                    app.kubernetes.io/name: {{name}}
                spec:
                  securityContext:
                    seccompProfile:
                      type: RuntimeDefault
                  containers:
                    - name: {{name}}
                      image: {{image}}
                      imagePullPolicy: IfNotPresent
                      ports:
                        - name: http
                          containerPort: {{port}}
                      resources:
                        requests:
                          cpu: {{cpu}}
                          memory: {{memory}}
                        limits:
                          cpu: {{cpu_limit}}
                          memory: {{memory_limit}}
                      readinessProbe:
                        httpGet:
                          path: {{health_path}}
                          port: http
                        periodSeconds: 10
                      livenessProbe:
                        httpGet:
                          path: {{health_path}}
                          port: http
                        initialDelaySeconds: 15
                        periodSeconds: 20
            ---
            apiVersion: v1
            kind: Service
            metadata:
              name: {{name}}
              namespace: {{namespace}}
              labels:
                app.kubernetes.io/name: {{name}}
            spec:
              type: {{service_type}}
              selector:
                app.kubernetes.io/name: {{name}}
              ports:
                - name: http
                  port: 80
                  targetPort: http
            """#
        ),
        KubeTemplate(
            id: "statefulset-postgres", name: "PostgreSQL StatefulSet", summary: "Single-replica Postgres with persistent storage, secret and headless service.",
            category: .workloads, symbol: "cylinder.split.1x2", tags: ["statefulset", "database"],
            parameters: [
                TemplateParameter("name", "Name", "postgres"), namespace,
                TemplateParameter("image", "Image", "postgres:17-alpine"),
                TemplateParameter("storage", "Storage Size", "10Gi"),
                TemplateParameter("storage_class", "Storage Class", "", help: "Leave empty for the cluster default"),
                TemplateParameter("database", "Database", "app"),
                TemplateParameter("user", "User", "app"),
                TemplateParameter("password", "Password", "change-me"),
            ],
            body: #"""
            apiVersion: v1
            kind: Secret
            metadata:
              name: {{name}}-credentials
              namespace: {{namespace}}
            type: Opaque
            stringData:
              POSTGRES_DB: {{database}}
              POSTGRES_USER: {{user}}
              POSTGRES_PASSWORD: {{password}}
            ---
            apiVersion: v1
            kind: Service
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              clusterIP: None
              selector:
                app.kubernetes.io/name: {{name}}
              ports:
                - name: postgres
                  port: 5432
            ---
            apiVersion: apps/v1
            kind: StatefulSet
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              serviceName: {{name}}
              replicas: 1
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
              template:
                metadata:
                  labels:
                    app.kubernetes.io/name: {{name}}
                spec:
                  containers:
                    - name: postgres
                      image: {{image}}
                      envFrom:
                        - secretRef:
                            name: {{name}}-credentials
                      env:
                        - name: PGDATA
                          value: /var/lib/postgresql/data/pgdata
                      ports:
                        - name: postgres
                          containerPort: 5432
                      readinessProbe:
                        exec:
                          command: ["pg_isready", "-U", "{{user}}"]
                        periodSeconds: 10
                      resources:
                        requests:
                          cpu: 250m
                          memory: 512Mi
                      volumeMounts:
                        - name: data
                          mountPath: /var/lib/postgresql/data
              volumeClaimTemplates:
                - metadata:
                    name: data
                  spec:
                    accessModes: ["ReadWriteOnce"]
            {{#if storage_class}}
                    storageClassName: {{storage_class}}
            {{/if}}
                    resources:
                      requests:
                        storage: {{storage}}
            """#
        ),
        KubeTemplate(
            id: "cronjob", name: "CronJob", summary: "Scheduled batch job with concurrency policy and history limits.",
            category: .workloads, symbol: "clock.arrow.circlepath", tags: ["cronjob", "batch"],
            parameters: [
                TemplateParameter("name", "Name", "nightly-task"), namespace,
                TemplateParameter("schedule", "Schedule (cron)", "0 2 * * *"),
                TemplateParameter("image", "Image", "busybox:1.37"),
                TemplateParameter("command", "Command", "echo hello from hexonetes"),
                TemplateParameter("timezone", "Time Zone", "Etc/UTC"),
            ],
            body: #"""
            apiVersion: batch/v1
            kind: CronJob
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              schedule: "{{schedule}}"
              timeZone: {{timezone}}
              concurrencyPolicy: Forbid
              successfulJobsHistoryLimit: 3
              failedJobsHistoryLimit: 3
              jobTemplate:
                spec:
                  backoffLimit: 2
                  ttlSecondsAfterFinished: 86400
                  template:
                    spec:
                      restartPolicy: OnFailure
                      containers:
                        - name: task
                          image: {{image}}
                          command: ["/bin/sh", "-c", "{{command}}"]
            """#
        ),
        KubeTemplate(
            id: "job", name: "Job", summary: "Run-to-completion job with parallelism and retries.",
            category: .workloads, symbol: "play.square", tags: ["job", "batch"],
            parameters: [
                TemplateParameter("name", "Name", "one-off"), namespace,
                TemplateParameter("image", "Image", "busybox:1.37"),
                TemplateParameter("command", "Command", "echo done"),
                TemplateParameter("completions", "Completions", "1", kind: .number),
                TemplateParameter("parallelism", "Parallelism", "1", kind: .number),
                TemplateParameter("backoff", "Backoff Limit", "3", kind: .number),
            ],
            body: #"""
            apiVersion: batch/v1
            kind: Job
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              completions: {{completions}}
              parallelism: {{parallelism}}
              backoffLimit: {{backoff}}
              ttlSecondsAfterFinished: 3600
              template:
                spec:
                  restartPolicy: Never
                  containers:
                    - name: main
                      image: {{image}}
                      command: ["/bin/sh", "-c", "{{command}}"]
            """#
        ),
        KubeTemplate(
            id: "daemonset", name: "DaemonSet (node agent)", summary: "Run an agent on every node, tolerating control-plane taints.",
            category: .workloads, symbol: "square.stack.3d.down.right", tags: ["daemonset"],
            parameters: [
                TemplateParameter("name", "Name", "node-agent"),
                TemplateParameter("namespace", "Namespace", "kube-system"),
                TemplateParameter("image", "Image", "fluent/fluent-bit:4.0"),
            ],
            body: #"""
            apiVersion: apps/v1
            kind: DaemonSet
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
              updateStrategy:
                type: RollingUpdate
              template:
                metadata:
                  labels:
                    app.kubernetes.io/name: {{name}}
                spec:
                  tolerations:
                    - operator: Exists
                  containers:
                    - name: agent
                      image: {{image}}
                      resources:
                        requests:
                          cpu: 50m
                          memory: 64Mi
                        limits:
                          memory: 256Mi
                      volumeMounts:
                        - name: varlog
                          mountPath: /var/log
                          readOnly: true
                  volumes:
                    - name: varlog
                      hostPath:
                        path: /var/log
            """#
        ),
    ]

    static let networking: [KubeTemplate] = [
        KubeTemplate(
            id: "ingress-tls", name: "Ingress with TLS", summary: "HTTP routing with cert-manager issued TLS certificate.",
            category: .networking, symbol: "arrow.triangle.branch", tags: ["ingress", "tls", "cert-manager"],
            parameters: [
                name, namespace,
                TemplateParameter("host", "Host", "app.example.com"),
                TemplateParameter("service", "Backend Service", "my-app"),
                TemplateParameter("service_port", "Service Port", "80", kind: .number),
                TemplateParameter("ingress_class", "Ingress Class", "nginx"),
                TemplateParameter("issuer", "Cluster Issuer", "letsencrypt-prod"),
            ],
            body: #"""
            apiVersion: networking.k8s.io/v1
            kind: Ingress
            metadata:
              name: {{name}}
              namespace: {{namespace}}
              annotations:
                cert-manager.io/cluster-issuer: {{issuer}}
            spec:
              ingressClassName: {{ingress_class}}
              tls:
                - hosts:
                    - {{host}}
                  secretName: {{name}}-tls
              rules:
                - host: {{host}}
                  http:
                    paths:
                      - path: /
                        pathType: Prefix
                        backend:
                          service:
                            name: {{service}}
                            port:
                              number: {{service_port}}
            """#
        ),
        KubeTemplate(
            id: "service-lb", name: "LoadBalancer Service", summary: "Expose pods externally via a cloud load balancer.",
            category: .networking, symbol: "point.3.connected.trianglepath.dotted", tags: ["service"],
            parameters: [
                name, namespace,
                TemplateParameter("selector", "Selector app label", "my-app"),
                TemplateParameter("port", "Port", "80", kind: .number),
                TemplateParameter("target_port", "Target Port", "8080", kind: .number),
            ],
            body: #"""
            apiVersion: v1
            kind: Service
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              type: LoadBalancer
              externalTrafficPolicy: Local
              selector:
                app.kubernetes.io/name: {{selector}}
              ports:
                - port: {{port}}
                  targetPort: {{target_port}}
                  protocol: TCP
            """#
        ),
        KubeTemplate(
            id: "netpol-default-deny", name: "Default-deny NetworkPolicy", summary: "Deny all ingress/egress in a namespace while allowing DNS.",
            category: .networking, symbol: "shield.lefthalf.filled", tags: ["networkpolicy", "security"],
            parameters: [namespace],
            body: #"""
            apiVersion: networking.k8s.io/v1
            kind: NetworkPolicy
            metadata:
              name: default-deny-all
              namespace: {{namespace}}
            spec:
              podSelector: {}
              policyTypes: ["Ingress", "Egress"]
              egress:
                - to:
                    - namespaceSelector: {}
                      podSelector:
                        matchLabels:
                          k8s-app: kube-dns
                  ports:
                    - protocol: UDP
                      port: 53
                    - protocol: TCP
                      port: 53
            """#
        ),
    ]

    static let config: [KubeTemplate] = [
        KubeTemplate(
            id: "configmap", name: "ConfigMap", summary: "Key/value configuration and an embedded config file.",
            category: .config, symbol: "doc.text", tags: ["configmap"],
            parameters: [
                TemplateParameter("name", "Name", "app-config"), namespace,
                TemplateParameter("log_level", "LOG_LEVEL", "info"),
            ],
            body: #"""
            apiVersion: v1
            kind: ConfigMap
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            data:
              LOG_LEVEL: {{log_level}}
              app.yaml: |
                server:
                  port: 8080
                features:
                  tracing: true
            """#
        ),
        KubeTemplate(
            id: "secret-opaque", name: "Secret (Opaque)", summary: "Credentials provided as stringData.",
            category: .config, symbol: "key", tags: ["secret"],
            parameters: [
                TemplateParameter("name", "Name", "app-secret"), namespace,
                TemplateParameter("key", "Key", "API_TOKEN"),
                TemplateParameter("value", "Value", "change-me"),
            ],
            body: #"""
            apiVersion: v1
            kind: Secret
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            type: Opaque
            stringData:
              {{key}}: "{{value}}"
            """#
        ),
        KubeTemplate(
            id: "registry-secret", name: "Image Pull Secret", summary: "Registry credentials for pulling private images (kubernetes.io/dockerconfigjson).",
            category: .config, symbol: "lock.rectangle.stack", tags: ["secret", "registry"],
            parameters: [
                TemplateParameter("name", "Name", "regcred"), namespace,
                TemplateParameter("server", "Registry server", "ghcr.io"),
                TemplateParameter("username", "Username", "my-user"),
                TemplateParameter("password", "Password / token", "change-me"),
            ],
            body: #"""
            apiVersion: v1
            kind: Secret
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            type: kubernetes.io/dockerconfigjson
            stringData:
              .dockerconfigjson: '{"auths":{"{{server}}":{"username":"{{username}}","password":"{{password}}"}}}'
            """#
        ),
        KubeTemplate(
            id: "pvc", name: "PersistentVolumeClaim", summary: "Request storage from a StorageClass.",
            category: .config, symbol: "externaldrive.badge.plus", tags: ["pvc", "storage"],
            parameters: [
                TemplateParameter("name", "Name", "data"), namespace,
                TemplateParameter("size", "Size", "20Gi"),
                TemplateParameter("access_mode", "Access Mode", "ReadWriteOnce", kind: .choice, options: ["ReadWriteOnce", "ReadWriteMany", "ReadOnlyMany", "ReadWriteOncePod"]),
                TemplateParameter("storage_class", "Storage Class", ""),
            ],
            body: #"""
            apiVersion: v1
            kind: PersistentVolumeClaim
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              accessModes: ["{{access_mode}}"]
            {{#if storage_class}}
              storageClassName: {{storage_class}}
            {{/if}}
              resources:
                requests:
                  storage: {{size}}
            """#
        ),
        KubeTemplate(
            id: "hpa", name: "HorizontalPodAutoscaler", summary: "CPU and memory based autoscaling for a Deployment.",
            category: .config, symbol: "arrow.up.left.and.arrow.down.right", tags: ["hpa", "autoscaling"],
            parameters: [
                name, namespace,
                TemplateParameter("min", "Min Replicas", "2", kind: .number),
                TemplateParameter("max", "Max Replicas", "10", kind: .number),
                TemplateParameter("cpu_target", "CPU Target %", "70", kind: .number),
                TemplateParameter("memory_target", "Memory Target %", "80", kind: .number),
            ],
            body: #"""
            apiVersion: autoscaling/v2
            kind: HorizontalPodAutoscaler
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              scaleTargetRef:
                apiVersion: apps/v1
                kind: Deployment
                name: {{name}}
              minReplicas: {{min}}
              maxReplicas: {{max}}
              metrics:
                - type: Resource
                  resource:
                    name: cpu
                    target:
                      type: Utilization
                      averageUtilization: {{cpu_target}}
                - type: Resource
                  resource:
                    name: memory
                    target:
                      type: Utilization
                      averageUtilization: {{memory_target}}
              behavior:
                scaleDown:
                  stabilizationWindowSeconds: 300
            """#
        ),
    ]

    static let security: [KubeTemplate] = [
        KubeTemplate(
            id: "rbac-namespace-reader", name: "ServiceAccount + Role + Binding", summary: "Namespaced service account with scoped permissions.",
            category: .security, symbol: "person.badge.key", tags: ["rbac", "serviceaccount"],
            parameters: [
                TemplateParameter("name", "Name", "ci-deployer"), namespace,
                TemplateParameter("verbs", "Verbs", "\"get\", \"list\", \"watch\", \"create\", \"update\", \"patch\""),
            ],
            body: #"""
            apiVersion: v1
            kind: ServiceAccount
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            ---
            apiVersion: rbac.authorization.k8s.io/v1
            kind: Role
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            rules:
              - apiGroups: ["", "apps", "batch"]
                resources: ["pods", "deployments", "services", "configmaps", "jobs"]
                verbs: [{{verbs}}]
            ---
            apiVersion: rbac.authorization.k8s.io/v1
            kind: RoleBinding
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            roleRef:
              apiGroup: rbac.authorization.k8s.io
              kind: Role
              name: {{name}}
            subjects:
              - kind: ServiceAccount
                name: {{name}}
                namespace: {{namespace}}
            """#
        ),
        KubeTemplate(
            id: "namespace-quota", name: "Team Namespace (Quota + Limits)", summary: "Namespace with ResourceQuota, LimitRange and PSA labels.",
            category: .security, symbol: "square.dashed.inset.filled", tags: ["namespace", "quota"],
            parameters: [
                TemplateParameter("namespace", "Namespace", "team-a"),
                TemplateParameter("cpu", "CPU Quota", "20"),
                TemplateParameter("memory", "Memory Quota", "64Gi"),
                TemplateParameter("gpu", "GPU Quota", "0", kind: .number),
                TemplateParameter("pss", "Pod Security Level", "baseline", kind: .choice, options: ["privileged", "baseline", "restricted"]),
            ],
            body: #"""
            apiVersion: v1
            kind: Namespace
            metadata:
              name: {{namespace}}
              labels:
                pod-security.kubernetes.io/enforce: {{pss}}
                pod-security.kubernetes.io/warn: restricted
            ---
            apiVersion: v1
            kind: ResourceQuota
            metadata:
              name: compute
              namespace: {{namespace}}
            spec:
              hard:
                requests.cpu: "{{cpu}}"
                requests.memory: {{memory}}
                limits.memory: {{memory}}
                requests.nvidia.com/gpu: "{{gpu}}"
                pods: "200"
            ---
            apiVersion: v1
            kind: LimitRange
            metadata:
              name: defaults
              namespace: {{namespace}}
            spec:
              limits:
                - type: Container
                  default:
                    cpu: 500m
                    memory: 512Mi
                  defaultRequest:
                    cpu: 100m
                    memory: 128Mi
            """#
        ),
        KubeTemplate(
            id: "pdb", name: "PodDisruptionBudget", summary: "Keep a minimum number of pods during voluntary disruptions.",
            category: .security, symbol: "shield.checkered", tags: ["pdb"],
            parameters: [name, namespace, TemplateParameter("min_available", "Min Available", "1")],
            body: #"""
            apiVersion: policy/v1
            kind: PodDisruptionBudget
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              minAvailable: {{min_available}}
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
            """#
        ),
    ]

    static let mlops: [KubeTemplate] = [
        KubeTemplate(
            id: "gpu-training-job", name: "GPU Training Job (PyTorch)", summary: "Multi-GPU PyTorch job with shared memory, a checkpoint volume and GPU tolerations. The default command is a runnable CUDA check.",
            category: .mlops, symbol: "cpu", tags: ["gpu", "training", "pytorch"],
            parameters: [
                TemplateParameter("name", "Name", "train-job"),
                TemplateParameter("namespace", "Namespace", "ml"),
                TemplateParameter("image", "Image", "pytorch/pytorch:2.14.1-cuda12.6-cudnn9-runtime"),
                TemplateParameter("command", "Command", "python -c \"import torch; n = torch.cuda.device_count(); print('CUDA devices:', n); x = torch.randn(4096, 4096, device='cuda' if n else 'cpu'); print((x @ x).sum().item())\""),
                TemplateParameter("gpus", "GPUs", "1", kind: .number),
                TemplateParameter("gpu_resource", "GPU Resource", "nvidia.com/gpu", kind: .choice, options: ["nvidia.com/gpu", "amd.com/gpu", "gpu.intel.com/i915"]),
                TemplateParameter("cpu", "CPU", "4"),
                TemplateParameter("memory", "Memory", "16Gi"),
                TemplateParameter("checkpoint_size", "Checkpoint volume size", "50Gi"),
            ],
            body: #"""
            apiVersion: v1
            kind: PersistentVolumeClaim
            metadata:
              name: {{name}}-checkpoints
              namespace: {{namespace}}
            spec:
              accessModes: ["ReadWriteOnce"]
              resources:
                requests:
                  storage: {{checkpoint_size}}
            ---
            apiVersion: batch/v1
            kind: Job
            metadata:
              name: {{name}}
              namespace: {{namespace}}
              labels:
                hexonetes.io/workload: training
            spec:
              backoffLimit: 1
              ttlSecondsAfterFinished: 604800
              template:
                metadata:
                  labels:
                    hexonetes.io/workload: training
                spec:
                  restartPolicy: Never
                  tolerations:
                    - key: {{gpu_resource}}
                      operator: Exists
                      effect: NoSchedule
                  containers:
                    - name: trainer
                      image: {{image}}
                      command: ["/bin/bash", "-c"]
                      args:
                        - |
                          {{command}}
                      env:
                        - name: GPUS
                          value: "{{gpus}}"
                        - name: CHECKPOINT_DIR
                          value: /checkpoints
                      resources:
                        requests:
                          cpu: "{{cpu}}"
                          memory: {{memory}}
                        limits:
                          memory: {{memory}}
                          {{gpu_resource}}: "{{gpus}}"
                      volumeMounts:
                        - name: dshm
                          mountPath: /dev/shm
                        - name: checkpoints
                          mountPath: /checkpoints
                  volumes:
                    - name: dshm
                      emptyDir:
                        medium: Memory
                        sizeLimit: 8Gi
                    - name: checkpoints
                      persistentVolumeClaim:
                        claimName: {{name}}-checkpoints
            """#
        ),
        KubeTemplate(
            id: "pytorchjob", name: "Distributed PyTorchJob (Kubeflow)", summary: "Multi-node DDP training with the Kubeflow training-operator (kubeflow.org/v1). Defaults to the runnable MNIST example on CPU.",
            category: .mlops, symbol: "point.3.filled.connected.trianglepath.dotted", tags: ["kubeflow", "distributed", "gpu"],
            parameters: [
                TemplateParameter("name", "Name", "pytorch-mnist"),
                TemplateParameter("namespace", "Namespace", "ml"),
                TemplateParameter("image", "Image", "docker.io/kubeflowkatib/pytorch-mnist-cpu:latest"),
                TemplateParameter("command", "Command", "python3 /opt/pytorch-mnist/mnist.py --epochs=1 --batch-size=64"),
                TemplateParameter("workers", "Workers", "2", kind: .number),
                TemplateParameter("use_gpu", "Use GPUs", "false", kind: .bool),
                TemplateParameter("gpus", "GPUs per replica", "1", kind: .number),
            ],
            body: #"""
            apiVersion: kubeflow.org/v1
            kind: PyTorchJob
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              runPolicy:
                cleanPodPolicy: None
              pytorchReplicaSpecs:
                Master:
                  replicas: 1
                  restartPolicy: OnFailure
                  template:
                    spec:
                      containers:
                        - name: pytorch
                          image: {{image}}
                          command: ["/bin/sh", "-c", "{{command}}"]
            {{#if use_gpu}}
                          resources:
                            limits:
                              nvidia.com/gpu: "{{gpus}}"
            {{/if}}
                Worker:
                  replicas: {{workers}}
                  restartPolicy: OnFailure
                  template:
                    spec:
                      containers:
                        - name: pytorch
                          image: {{image}}
                          command: ["/bin/sh", "-c", "{{command}}"]
            {{#if use_gpu}}
                          resources:
                            limits:
                              nvidia.com/gpu: "{{gpus}}"
            {{/if}}
            """#
        ),
        KubeTemplate(
            id: "vllm-server", name: "vLLM Inference Server", summary: "OpenAI-compatible LLM serving with vLLM on GPU.",
            category: .mlops, symbol: "text.bubble", tags: ["llm", "inference", "gpu", "vllm"],
            parameters: [
                TemplateParameter("name", "Name", "vllm"),
                TemplateParameter("namespace", "Namespace", "inference"),
                TemplateParameter("model", "Model", "Qwen/Qwen2.5-7B-Instruct"),
                TemplateParameter("image", "Image", "vllm/vllm-openai:v0.31.0"),
                TemplateParameter("gpus", "GPUs (tensor parallel)", "1", kind: .number),
                TemplateParameter("max_len", "Max Model Length", "8192", kind: .number),
                TemplateParameter("hf_secret", "HF Token Secret", "hf-token"),
                TemplateParameter("cache_size", "Model Cache Size", "100Gi"),
            ],
            body: #"""
            apiVersion: v1
            kind: PersistentVolumeClaim
            metadata:
              name: {{name}}-cache
              namespace: {{namespace}}
            spec:
              accessModes: ["ReadWriteOnce"]
              resources:
                requests:
                  storage: {{cache_size}}
            ---
            apiVersion: apps/v1
            kind: Deployment
            metadata:
              name: {{name}}
              namespace: {{namespace}}
              labels:
                app.kubernetes.io/name: {{name}}
                hexonetes.io/workload: inference
            spec:
              replicas: 1
              strategy:
                type: Recreate
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
              template:
                metadata:
                  labels:
                    app.kubernetes.io/name: {{name}}
                spec:
                  containers:
                    - name: vllm
                      image: {{image}}
                      args:
                        - --model={{model}}
                        - --tensor-parallel-size={{gpus}}
                        - --max-model-len={{max_len}}
                        - --port=8000
                      env:
                        - name: HUGGING_FACE_HUB_TOKEN
                          valueFrom:
                            secretKeyRef:
                              name: {{hf_secret}}
                              key: token
                              optional: true
                      ports:
                        - name: http
                          containerPort: 8000
                      startupProbe:
                        httpGet:
                          path: /health
                          port: http
                        periodSeconds: 10
                        failureThreshold: 90
                      readinessProbe:
                        httpGet:
                          path: /health
                          port: http
                        periodSeconds: 10
                      resources:
                        limits:
                          nvidia.com/gpu: "{{gpus}}"
                      volumeMounts:
                        - name: cache
                          mountPath: /root/.cache/huggingface
                        - name: dshm
                          mountPath: /dev/shm
                  volumes:
                    - name: cache
                      persistentVolumeClaim:
                        claimName: {{name}}-cache
                    - name: dshm
                      emptyDir:
                        medium: Memory
                        sizeLimit: 8Gi
            ---
            apiVersion: v1
            kind: Service
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              selector:
                app.kubernetes.io/name: {{name}}
              ports:
                - name: http
                  port: 8000
                  targetPort: http
            """#
        ),
        KubeTemplate(
            id: "ollama", name: "Ollama Server", summary: "Self-hosted Ollama with persistent model storage.",
            category: .mlops, symbol: "sparkles", tags: ["llm", "ollama"],
            parameters: [
                TemplateParameter("name", "Name", "ollama"),
                TemplateParameter("namespace", "Namespace", "inference"),
                TemplateParameter("storage", "Model Storage", "50Gi"),
                TemplateParameter("gpu", "Use GPU", "false", kind: .bool),
            ],
            body: #"""
            apiVersion: v1
            kind: PersistentVolumeClaim
            metadata:
              name: {{name}}-models
              namespace: {{namespace}}
            spec:
              accessModes: ["ReadWriteOnce"]
              resources:
                requests:
                  storage: {{storage}}
            ---
            apiVersion: apps/v1
            kind: Deployment
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              replicas: 1
              strategy:
                type: Recreate
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
              template:
                metadata:
                  labels:
                    app.kubernetes.io/name: {{name}}
                spec:
                  containers:
                    - name: ollama
                      image: ollama/ollama:0.40.4
                      ports:
                        - name: http
                          containerPort: 11434
            {{#if gpu}}
                      resources:
                        limits:
                          nvidia.com/gpu: 1
            {{/if}}
                      volumeMounts:
                        - name: models
                          mountPath: /root/.ollama
                  volumes:
                    - name: models
                      persistentVolumeClaim:
                        claimName: {{name}}-models
            ---
            apiVersion: v1
            kind: Service
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              selector:
                app.kubernetes.io/name: {{name}}
              ports:
                - name: http
                  port: 11434
                  targetPort: http
            """#
        ),
        KubeTemplate(
            id: "jupyter", name: "Jupyter Notebook (GPU optional)", summary: "JupyterLab workspace with persistent home and token auth.",
            category: .mlops, symbol: "book.pages", tags: ["jupyter", "notebook"],
            parameters: [
                TemplateParameter("name", "Name", "jupyter"),
                TemplateParameter("namespace", "Namespace", "ml"),
                TemplateParameter("image", "Image", "quay.io/jupyter/pytorch-notebook:latest"),
                TemplateParameter("token", "Access Token", "hexonetes"),
                TemplateParameter("storage", "Home Size", "20Gi"),
                TemplateParameter("gpu", "Attach GPU", "false", kind: .bool),
            ],
            body: #"""
            apiVersion: v1
            kind: PersistentVolumeClaim
            metadata:
              name: {{name}}-home
              namespace: {{namespace}}
            spec:
              accessModes: ["ReadWriteOnce"]
              resources:
                requests:
                  storage: {{storage}}
            ---
            apiVersion: apps/v1
            kind: Deployment
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              replicas: 1
              strategy:
                type: Recreate
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
              template:
                metadata:
                  labels:
                    app.kubernetes.io/name: {{name}}
                spec:
                  securityContext:
                    fsGroup: 100
                  containers:
                    - name: notebook
                      image: {{image}}
                      args: ["start-notebook.py", "--IdentityProvider.token={{token}}"]
                      ports:
                        - name: http
                          containerPort: 8888
                      resources:
                        requests:
                          cpu: "1"
                          memory: 4Gi
            {{#if gpu}}
                        limits:
                          nvidia.com/gpu: 1
            {{/if}}
                      volumeMounts:
                        - name: home
                          mountPath: /home/jovyan/work
                  volumes:
                    - name: home
                      persistentVolumeClaim:
                        claimName: {{name}}-home
            ---
            apiVersion: v1
            kind: Service
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              selector:
                app.kubernetes.io/name: {{name}}
              ports:
                - name: http
                  port: 8888
                  targetPort: http
            """#
        ),
        KubeTemplate(
            id: "kserve-isvc", name: "KServe InferenceService", summary: "Serverless model serving with KServe (sklearn, pytorch, huggingface...).",
            category: .mlops, symbol: "bolt.horizontal", tags: ["kserve", "inference"],
            parameters: [
                TemplateParameter("name", "Name", "sklearn-iris"),
                TemplateParameter("namespace", "Namespace", "inference"),
                TemplateParameter("format", "Model Format", "sklearn", kind: .choice, options: ["sklearn", "xgboost", "pytorch", "tensorflow", "onnx", "huggingface", "lightgbm", "mlflow", "triton"]),
                TemplateParameter("storage_uri", "Storage URI", "gs://kfserving-examples/models/sklearn/1.0/model"),
                TemplateParameter("protocol", "Inference protocol", "v1", kind: .choice, options: ["v1", "v2"], help: "MLflow models need v2"),
                TemplateParameter("min_replicas", "Min Replicas", "1", kind: .number),
                TemplateParameter("max_replicas", "Max Replicas", "3", kind: .number),
            ],
            body: #"""
            apiVersion: serving.kserve.io/v1beta1
            kind: InferenceService
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              predictor:
                minReplicas: {{min_replicas}}
                maxReplicas: {{max_replicas}}
                model:
                  modelFormat:
                    name: {{format}}
                  protocolVersion: {{protocol}}
                  storageUri: {{storage_uri}}
                  resources:
                    requests:
                      cpu: 500m
                      memory: 1Gi
            """#
        ),
        KubeTemplate(
            id: "ray-cluster", name: "Ray Cluster (KubeRay)", summary: "Ray head + autoscaling GPU worker group for distributed Python/ML.",
            category: .mlops, symbol: "sun.max", tags: ["ray", "distributed"],
            parameters: [
                TemplateParameter("name", "Name", "raycluster"),
                TemplateParameter("namespace", "Namespace", "ml"),
                TemplateParameter("image", "Image", "rayproject/ray:2.59.0-py311-gpu"),
                TemplateParameter("min_workers", "Min Workers", "1", kind: .number),
                TemplateParameter("max_workers", "Max Workers", "4", kind: .number),
                TemplateParameter("gpus", "GPUs per Worker", "1", kind: .number),
            ],
            body: #"""
            apiVersion: ray.io/v1
            kind: RayCluster
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              enableInTreeAutoscaling: true
              headGroupSpec:
                rayStartParams:
                  dashboard-host: 0.0.0.0
                template:
                  spec:
                    containers:
                      - name: ray-head
                        image: {{image}}
                        ports:
                          - containerPort: 6379
                            name: gcs
                          - containerPort: 8265
                            name: dashboard
                          - containerPort: 10001
                            name: client
                        resources:
                          requests:
                            cpu: "2"
                            memory: 8Gi
              workerGroupSpecs:
                - groupName: gpu-workers
                  replicas: {{min_workers}}
                  minReplicas: {{min_workers}}
                  maxReplicas: {{max_workers}}
                  rayStartParams: {}
                  template:
                    spec:
                      containers:
                        - name: ray-worker
                          image: {{image}}
                          resources:
                            requests:
                              cpu: "4"
                              memory: 16Gi
                            limits:
                              nvidia.com/gpu: "{{gpus}}"
            """#
        ),
        KubeTemplate(
            id: "mlflow", name: "MLflow Tracking Server", summary: "MLflow 3 with a persistent SQLite store and artifact proxy by default; switch to Postgres + S3 for production.",
            category: .mlops, symbol: "chart.line.uptrend.xyaxis", tags: ["mlflow", "tracking"],
            parameters: [
                TemplateParameter("name", "Name", "mlflow"),
                TemplateParameter("namespace", "Namespace", "ml"),
                TemplateParameter("storage", "Volume size", "20Gi"),
                TemplateParameter("external", "Use Postgres + S3", "false", kind: .bool),
                TemplateParameter("backend_uri", "Backend store URI (external)", "postgresql://mlflow:mlflow@postgres:5432/mlflow"),
                TemplateParameter("artifact_root", "Artifact destination (external)", "s3://mlflow-artifacts/"),
                TemplateParameter("s3_endpoint", "S3 endpoint URL (external, optional)", "http://minio.minio:9000"),
                TemplateParameter("s3_secret", "Secret with AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY", "mlflow-s3"),
            ],
            body: #"""
            apiVersion: v1
            kind: PersistentVolumeClaim
            metadata:
              name: {{name}}-data
              namespace: {{namespace}}
            spec:
              accessModes: ["ReadWriteOnce"]
              resources:
                requests:
                  storage: {{storage}}
            ---
            apiVersion: apps/v1
            kind: Deployment
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              replicas: 1
              strategy:
                type: Recreate
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
              template:
                metadata:
                  labels:
                    app.kubernetes.io/name: {{name}}
                spec:
                  containers:
                    - name: mlflow
                      image: ghcr.io/mlflow/mlflow:v3.17.1-full
                      command: ["mlflow", "server"]
                      args:
                        - --host=0.0.0.0
                        - --port=5000
            {{#if external}}
                        - --backend-store-uri={{backend_uri}}
                        - --artifacts-destination={{artifact_root}}
            {{/if}}
            {{#if !external}}
                        - --backend-store-uri=sqlite:////mlflow/mlflow.db
                        - --artifacts-destination=/mlflow/artifacts
            {{/if}}
                        - --serve-artifacts
            {{#if external}}
                      env:
                        - name: MLFLOW_S3_ENDPOINT_URL
                          value: {{s3_endpoint}}
                      envFrom:
                        - secretRef:
                            name: {{s3_secret}}
            {{/if}}
                      ports:
                        - name: http
                          containerPort: 5000
                      readinessProbe:
                        httpGet:
                          path: /health
                          port: http
                        periodSeconds: 10
                      resources:
                        requests:
                          cpu: 250m
                          memory: 1Gi
                      volumeMounts:
                        - name: data
                          mountPath: /mlflow
                  volumes:
                    - name: data
                      persistentVolumeClaim:
                        claimName: {{name}}-data
            ---
            apiVersion: v1
            kind: Service
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              selector:
                app.kubernetes.io/name: {{name}}
              ports:
                - name: http
                  port: 5000
                  targetPort: http
            """#
        ),
        KubeTemplate(
            id: "triton", name: "NVIDIA Triton Inference Server", summary: "Multi-framework model serving with a model repository.",
            category: .mlops, symbol: "triangle", tags: ["triton", "inference", "gpu"],
            parameters: [
                TemplateParameter("name", "Name", "triton"),
                TemplateParameter("namespace", "Namespace", "inference"),
                TemplateParameter("model_repository", "Model Repository", "s3://models/triton"),
                TemplateParameter("image", "Image", "nvcr.io/nvidia/tritonserver:24.10-py3"),
            ],
            body: #"""
            apiVersion: apps/v1
            kind: Deployment
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              replicas: 1
              selector:
                matchLabels:
                  app.kubernetes.io/name: {{name}}
              template:
                metadata:
                  labels:
                    app.kubernetes.io/name: {{name}}
                spec:
                  containers:
                    - name: triton
                      image: {{image}}
                      args: ["tritonserver", "--model-repository={{model_repository}}", "--strict-model-config=false"]
                      ports:
                        - name: http
                          containerPort: 8000
                        - name: grpc
                          containerPort: 8001
                        - name: metrics
                          containerPort: 8002
                      readinessProbe:
                        httpGet:
                          path: /v2/health/ready
                          port: http
                      resources:
                        limits:
                          nvidia.com/gpu: "1"
            ---
            apiVersion: v1
            kind: Service
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              selector:
                app.kubernetes.io/name: {{name}}
              ports:
                - name: http
                  port: 8000
                - name: grpc
                  port: 8001
                - name: metrics
                  port: 8002
            """#
        ),
        KubeTemplate(
            id: "batch-inference", name: "Batch Inference CronJob", summary: "Scheduled offline scoring with optional GPU. Replace the image and command with your scorer.",
            category: .mlops, symbol: "tray.full", tags: ["batch", "inference"],
            parameters: [
                TemplateParameter("name", "Name", "nightly-scoring"),
                TemplateParameter("namespace", "Namespace", "ml"),
                TemplateParameter("schedule", "Schedule", "0 3 * * *"),
                TemplateParameter("image", "Image", "python:3.13-slim"),
                TemplateParameter("command", "Command", "echo scoring $INPUT_URI into $OUTPUT_URI"),
                TemplateParameter("input", "Input URI", "s3://data/daily/"),
                TemplateParameter("output", "Output URI", "s3://predictions/daily/"),
                TemplateParameter("gpu", "Use GPU", "false", kind: .bool),
            ],
            body: #"""
            apiVersion: batch/v1
            kind: CronJob
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              schedule: "{{schedule}}"
              concurrencyPolicy: Forbid
              successfulJobsHistoryLimit: 3
              failedJobsHistoryLimit: 3
              jobTemplate:
                spec:
                  backoffLimit: 1
                  template:
                    spec:
                      restartPolicy: Never
                      containers:
                        - name: scorer
                          image: {{image}}
                          command: ["/bin/sh", "-c"]
                          args:
                            - |
                              {{command}}
                          env:
                            - name: INPUT_URI
                              value: "{{input}}"
                            - name: OUTPUT_URI
                              value: "{{output}}"
            {{#if gpu}}
                          resources:
                            limits:
                              nvidia.com/gpu: "1"
            {{/if}}
            """#
        ),
    ]

    static let operations: [KubeTemplate] = [
        KubeTemplate(
            id: "debug-pod", name: "Network Debug Pod", summary: "netshoot toolbox pod for DNS/HTTP/TCP troubleshooting.",
            category: .operations, symbol: "stethoscope", tags: ["debug"],
            parameters: [TemplateParameter("name", "Name", "netshoot"), namespace, TemplateParameter("node", "Pin to Node (optional)", "")],
            body: #"""
            apiVersion: v1
            kind: Pod
            metadata:
              name: {{name}}
              namespace: {{namespace}}
              labels:
                hexonetes.io/debug: "true"
            spec:
            {{#if node}}
              nodeName: {{node}}
            {{/if}}
              containers:
                - name: netshoot
                  image: nicolaka/netshoot:latest
                  command: ["sleep", "infinity"]
              terminationGracePeriodSeconds: 0
            """#
        ),
        KubeTemplate(
            id: "gpu-smoke-test", name: "GPU Smoke Test", summary: "Runs nvidia-smi to verify GPU scheduling and drivers.",
            category: .operations, symbol: "checkmark.seal", tags: ["gpu", "debug"],
            parameters: [TemplateParameter("name", "Name", "gpu-smoke-test"), namespace],
            body: #"""
            apiVersion: v1
            kind: Pod
            metadata:
              name: {{name}}
              namespace: {{namespace}}
            spec:
              restartPolicy: Never
              containers:
                - name: cuda
                  image: nvidia/cuda:12.9.2-base-ubuntu24.04
                  command: ["nvidia-smi"]
                  env:
                    - name: NVIDIA_DISABLE_REQUIRE
                      value: "true"
                  resources:
                    limits:
                      nvidia.com/gpu: "1"
              tolerations:
                - key: nvidia.com/gpu
                  operator: Exists
                  effect: NoSchedule
            """#
        ),
        KubeTemplate(
            id: "priority-class", name: "PriorityClass", summary: "Scheduling priority for critical workloads.",
            category: .operations, symbol: "flag", tags: ["scheduling"],
            parameters: [TemplateParameter("name", "Name", "high-priority"), TemplateParameter("value", "Value", "100000", kind: .number), TemplateParameter("preempt", "Allow Preemption", "true", kind: .bool)],
            body: #"""
            apiVersion: scheduling.k8s.io/v1
            kind: PriorityClass
            metadata:
              name: {{name}}
            value: {{value}}
            globalDefault: false
            {{#if !preempt}}
            preemptionPolicy: Never
            {{/if}}
            description: Created with Hexonetes
            """#
        ),
    ]
}
