module "apis" {
  source     = "../../modules/apis"
  project_id = var.project_id
}

module "iam" {
  source     = "../../modules/iam"
  project_id = var.project_id
  region     = var.region
  depends_on = [module.apis]
}

module "pubsub" {
  source     = "../../modules/pubsub"
  project_id = var.project_id
  region     = var.region
  depends_on = [module.apis]
}

module "bigquery" {
  source     = "../../modules/bigquery"
  project_id = var.project_id
  region     = var.region
  depends_on = [module.apis]
}

module "storage" {
  source        = "../../modules/storage"
  project_id    = var.project_id
  region        = var.region
  force_destroy = var.force_destroy
  depends_on    = [module.apis]
}

module "composer" {
  source      = "../../modules/composer"
  project_id  = var.project_id
  region      = var.region
  name        = var.composer_name
  cf_sa_email = module.iam.cf_sa_email
  depends_on  = [module.apis, module.iam]
}