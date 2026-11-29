variable "project_id" { 
  default = "yt-comments-sentiment-7421" 
} 

variable "composer_name" { 
  default = "yt-pipeline-composer" 
}  

variable "region" { 
  default = "europe-west9" 
}

variable "force_destroy" {
  type    = bool
  default = true
}

