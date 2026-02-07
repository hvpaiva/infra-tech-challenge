# --- Cluster Kind com Calico CNI ---
module "cluster" {
  source = "../../../modules/cluster-kind"

  cluster_name = var.cluster_name
}
