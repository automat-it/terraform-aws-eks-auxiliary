# Cluster Autoscaler
locals {
  # Helm override values
  cluster_autoscaler_helm_values = <<EOF
    autoDiscovery:
      clusterName: ${var.cluster_name}
    awsRegion: ${var.aws_region}
    rbac:
      create : true
    %{~if coalesce(var.services.cluster-autoscaler.node_selector, {}) != {} ~}
    nodeSelector:
    %{~for key, value in var.services.cluster-autoscaler.node_selector~}
      ${key}: ${value}
    %{~endfor~}
    %{~endif~}
    %{~if coalesce(var.services.cluster-autoscaler.node_selector, {}) != {} || coalesce(var.services.cluster-autoscaler.additional_tolerations, []) != []~}
    tolerations:
    %{~for key, value in var.services.cluster-autoscaler.node_selector~}
      - key: dedicated
        operator: Equal
        value: ${value}
        effect: NoSchedule
    %{~endfor~}
    %{~if var.services.aws-alb-ingress-controller.additional_tolerations != null~}
    %{~for i in var.services.aws-alb-ingress-controller.additional_tolerations~}
      - key: ${i.key}
        operator: ${i.operator}
        value: ${i.value}
        effect: ${i.effect}
        %{~if i.tolerationSeconds != null~}
        tolerationSeconds: ${i.tolerationSeconds}
        %{~endif~}
    %{~endfor~}
    %{~endif}
    %{~else~}
    tolerations: []
    %{~endif~}
    rbac:
      serviceAccount:
        create: true
        name: ${try(var.services.cluster-autoscaler.service_account_name, null) != null ? var.services.cluster-autoscaler.service_account_name : ""}
        annotations:
          eks.amazonaws.com/role-arn: ${try(var.services.cluster-autoscaler.iam_role_arn, null) != null ? var.services.cluster-autoscaler.iam_role_arn : "arn:aws:iam::${var.account_id}:role/${var.cluster_name}-cluster-autoscaler-iam-role"}
    %{~if var.services.cluster-autoscaler.service_monitor.enabled~}
    serviceMonitor:
      enabled: true
      %{~if var.services.cluster-autoscaler.service_monitor.namespace != ""~}
      namespace: ${var.services.cluster-autoscaler.service_monitor.namespace}
      %{~endif~}
      interval: ${var.services.cluster-autoscaler.service_monitor.interval}
      scrapeTimeout: ${var.services.cluster-autoscaler.service_monitor.scrape_timeout}
      %{~if length(var.services.cluster-autoscaler.service_monitor.labels) > 0~}
      selector:
        matchLabels:
        %{~for key, value in var.services.cluster-autoscaler.service_monitor.labels~}
          ${key}: "${value}"
        %{~endfor~}
      %{~endif~}
    %{~endif~}
    EOF

  # AWS IAM IAM
  cluster_autoscaler_iam_policy_json = <<-EOF
    {
      "Version": "2012-10-17",
      "Statement": [
        {
          "Effect": "Allow",
          "Action": [
            "autoscaling:DescribeAutoScalingGroups",
            "autoscaling:DescribeAutoScalingInstances",
            "autoscaling:DescribeTags",
            "autoscaling:DescribeLaunchConfigurations",
            "ec2:DescribeLaunchTemplates",
            "ec2:DescribeLaunchTemplateVersions",
            "ec2:DescribeInstanceTypes"
          ],
          "Resource": "*"
        },
        {
          "Effect": "Allow",
          "Action": [
            "autoscaling:BatchDeleteScheduledAction",
            "autoscaling:BatchPutScheduledUpdateGroupAction",
            "autoscaling:SetDesiredCapacity",
            "autoscaling:UpdateAutoScalingGroup",
            "autoscaling:TerminateInstanceInAutoScalingGroup",
            "autoscaling:DeleteScheduledAction",
            "autoscaling:PutScheduledUpdateGroupAction"
          ],
          "Resource": "arn:aws:autoscaling:${var.aws_region}:${var.account_id}:autoScalingGroup:*:autoScalingGroupName/*",
          "Condition": {
            "StringEquals": {
              "aws:ResourceTag/k8s.io/cluster-autoscaler/enabled": "true",
              "aws:ResourceTag/kubernetes.io/cluster/${var.cluster_name}": "owned"
            }
          }
        },
        {
          "Effect": "Allow",
          "Action": "eks:DescribeNodegroup",
          "Resource": "arn:aws:eks:${var.aws_region}:${var.account_id}:nodegroup/${var.cluster_name}/*/*"
        }
      ]
    }
    EOF
}

################################################################################
# Cluster Autoscaler helm
################################################################################
module "cluster-autoscaler" {
  source               = "./modules/helm-chart"
  count                = var.services.cluster-autoscaler.enabled ? 1 : 0
  name                 = var.services.cluster-autoscaler.chart_name
  repository           = "https://kubernetes.github.io/autoscaler"
  chart                = "cluster-autoscaler"
  namespace            = var.services.cluster-autoscaler.namespace
  helm_version         = coalesce(var.services.cluster-autoscaler.helm_version, local.chart_versions["cluster-autoscaler"])
  service_account_name = var.services.cluster-autoscaler.service_account_name
  iam_role_name        = coalesce(var.services.cluster-autoscaler.iam_role_name, "${var.cluster_name}-cluster-autoscaler-iam-role")
  iam_policy_json      = coalesce(var.services.cluster-autoscaler.iam_policy_json, local.cluster_autoscaler_iam_policy_json)
  iam_openid_provider  = var.iam_openid_provider

  values = [
    local.cluster_autoscaler_helm_values,
    var.services.cluster-autoscaler.additional_helm_values
  ]

  depends_on = [kubernetes_namespace_v1.general]
}
