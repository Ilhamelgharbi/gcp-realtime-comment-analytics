# GCP Real-Time Comment Analytics

A real-time streaming data pipeline on Google Cloud: it pulls YouTube comments, cleans them in a streaming job, scores their sentiment with Google's Natural Language API, and stores the results in BigQuery. Infrastructure is provisioned with **Terraform**, deployed with **Ansible**, scheduled by **Cloud Composer (Airflow)** and triggered from **Jenkins**.

![GCP](https://img.shields.io/badge/Cloud-Google%20Cloud-4285F4?logo=googlecloud&logoColor=white)
![Terraform](https://img.shields.io/badge/IaC-Terraform-7B42BC?logo=terraform&logoColor=white)
![Airflow](https://img.shields.io/badge/Orchestration-Airflow-017CEE?logo=apacheairflow&logoColor=white)
![Beam](https://img.shields.io/badge/Streaming-Apache%20Beam%20%2F%20Dataflow-E25A1C)
![Ansible](https://img.shields.io/badge/Deploy-Ansible-EE0000?logo=ansible&logoColor=white)
![Jenkins](https://img.shields.io/badge/CI-Jenkins-D24939?logo=jenkins&logoColor=white)

---

## Overview

Comments are fetched from the YouTube API every hour and flow through a continuously running streaming job (**Pub/Sub → Dataflow → BigQuery**). A scheduled Airflow task then scores each comment's sentiment with Google's Natural Language API.

---

## Architecture

```mermaid
flowchart LR
    A[Cloud Composer<br/>Airflow DAG, hourly] -->|1. HTTP POST| B[Cloud Function<br/>yt-ingestion-fn]
    B -->|fetch comment threads| Y[(YouTube Data API v3)]
    B -->|2. publish JSON| C[[Pub/Sub topic<br/>yt-comments-topic]]
    C -->|3. streaming read| D[Dataflow<br/>Apache Beam job]
    D -->|clean text, append| E[(BigQuery<br/>comments)]
    A -->|4. run task| F[Cloud Natural Language API]
    E -->|read comments| F
    F -->|score + magnitude| G[(BigQuery<br/>sentiment)]
```

1. Airflow calls the ingestion Cloud Function every hour.
2. The function fetches the channel's latest comment threads and publishes each one to Pub/Sub as `{"id": ..., "comment": ...}`.
3. A streaming Dataflow job reads Pub/Sub, lowercases the text, removes URLs and non-letter characters, and appends rows to `comments`.
4. A second Airflow task reads comments from BigQuery, calls the Natural Language API, and writes the score and magnitude to `sentiment`.

---

## Tech stack

| Layer | Technology |
|---|---|
| Ingestion | Cloud Functions (2nd gen, Python), YouTube Data API v3 |
| Messaging | Pub/Sub |
| Stream processing | Apache Beam (Python SDK) on Dataflow |
| Storage | BigQuery, Cloud Storage |
| NLP | Cloud Natural Language API (pretrained sentiment) |
| Orchestration | Cloud Composer 3 (Airflow 2.10) |
| Infrastructure as code | Terraform, with modules: `apis`, `iam`, `pubsub`, `bigquery`, `storage`, `composer` |
| Deployment | Ansible |
| CI | Jenkins on a Compute Engine VM |

---

## Repository structure

```
.
├── app/                          # Cloud Function: YouTube -> Pub/Sub
│   ├── main.py
│   ├── requirements.txt
│   └── config.example.yaml       # copy to config.yaml (git-ignored)
├── dataflow/                     # Streaming job: Pub/Sub -> clean -> BigQuery
│   ├── pipeline.py
│   ├── config.yaml
│   ├── requirements.txt
│   └── setup.py
├── dags/
│   └── yt_pipeline_dag.py        # Airflow DAG (hourly)
├── ml/
│   └── pretrained_sentiment.py   # Natural Language API -> BigQuery
├── ansible/
│   ├── inventory
│   ├── group_vars/all.yml
│   └── playbooks/
│       ├── deploy_cf.yml
│       ├── deploy_dataflow.yml
│       ├── deploy_dag.yml
│       └── run_pretrained_sentiment.yml
├── infra/
│   ├── modules/                  # apis, iam, pubsub, bigquery, storage, composer
│   └── envs/dev/                 # run Terraform from here
└── Jenkinsfile
```

---

## Data model

**`youtube_comments.comments`** (written by Dataflow)

| Column | Type | Notes |
|---|---|---|
| `comment_id` | STRING | YouTube comment ID |
| `comment_text` | STRING | Lowercased; URLs and non `a-z` characters removed |
| `published_at` | TIMESTAMP | Processing time (UTC), not the original post time |

**`youtube_comments.sentiment`** (written by the ML task)

| Column | Type | Notes |
|---|---|---|
| `comment_id` | STRING | |
| `comment_text` | STRING | |
| `sentiment_score` | FLOAT | -1.0 (negative) to +1.0 (positive) |
| `sentiment_magnitude` | FLOAT | Strength of emotion, 0 and above |

---

## Getting started

### Prerequisites

- A Google Cloud project **with billing enabled**
- A **YouTube Data API v3 key** (see step 2) and a channel ID to analyse
- `gcloud`, Terraform 1.5+, Ansible, Python 3.10+, Git

Everything uses one region, `us-central1`. This guide runs in **Cloud Shell**, which has `gcloud` and Git but not Terraform:

```bash
mkdir -p ~/bin && cd /tmp
VER=$(curl -s https://checkpoint-api.hashicorp.com/v1/check/terraform | jq -r .current_version)
wget -q https://releases.hashicorp.com/terraform/${VER}/terraform_${VER}_linux_amd64.zip
unzip -o terraform_${VER}_linux_amd64.zip && mv terraform ~/bin/
echo 'export PATH=$HOME/bin:$HOME/.local/bin:$PATH' >> ~/.bashrc && source ~/.bashrc
pip install --user ansible
```

### 1. Create the project and clone the repo

```bash
export PROJECT_ID="<your-project-id>"
export REGION="us-central1"
gcloud config set project $PROJECT_ID

git clone https://github.com/Ilhamelgharbi/gcp-realtime-comment-analytics.git
cd gcp-realtime-comment-analytics

# replace the original project ID everywhere
grep -rl "yt-comments-sentiment-7421" --exclude-dir=.git . | xargs sed -i "s/yt-comments-sentiment-7421/$PROJECT_ID/g"
```

### 2. Configure the YouTube key and channel

Create a key under *APIs & Services > Credentials > Create credentials > API key* and restrict it to **YouTube Data API v3**. Your channel ID is in *YouTube Studio > Settings > Channel > Advanced settings* and starts with `UC`.

```bash
cp app/config.example.yaml app/config.yaml
```

```yaml
youtube_api_key: "<YOUR_YOUTUBE_API_KEY>"
channel_id: "<CHANNEL_ID>"
max_results: 50
pubsub_topic: "yt-comments-topic"
```

`app/config.yaml` is git-ignored. **Never commit an API key.**

### 3. Provision the infrastructure

```bash
cd infra/envs/dev
terraform init
terraform plan -out=tfplan -var="project_id=$PROJECT_ID" -var="region=$REGION"
terraform apply tfplan
cd ../../..
```

This enables the APIs and creates the `cloud-fn-sa` service account with its roles, the Pub/Sub topic, the BigQuery dataset and tables, two buckets, and the Composer environment. **Composer takes about 20 to 40 minutes.**

### 4. Deploy

Run from the repository root, in this order.

```bash
printf '[local]\nlocalhost ansible_connection=local\n' > ansible/inventory

# 1. Cloud Function
ansible-playbook -i ansible/inventory ansible/playbooks/deploy_cf.yml

# 2. Streaming Dataflow job
ansible-playbook -i ansible/inventory ansible/playbooks/deploy_dataflow.yml
```

The Dataflow playbook submits the job and then **keeps waiting**, because a streaming job never ends. Open *Dataflow > Jobs* in the console, wait for the status **Running**, then press `Ctrl+C`. The job keeps running on Google's side.

> **Run the Dataflow step only once.** Each run submits a *new* job and does not replace the old one. Several jobs reading the same topic write every message several times. List and cancel extras with `gcloud dataflow jobs list --region $REGION --status=active`.

Then send comments through the pipeline and score them:

```bash
# 3. Fetch comments (should print "Comments pushed to Pub/Sub (N messages).")
gcloud functions call yt-ingestion-fn --region $REGION

# 4. Sentiment scoring
ansible-playbook -i ansible/inventory ansible/playbooks/run_pretrained_sentiment.yml

# 5. Airflow DAG + ml package into Composer
ansible-playbook -i ansible/inventory ansible/playbooks/deploy_dag.yml
```

Open the Airflow UI (*Composer > Airflow webserver*), unpause **`yt_comments_pipeline`** and trigger it. It runs hourly: `trigger_ingest >> pretrained_sentiment`.

### 5. Verify

```sql
SELECT COUNT(*) AS total_rows, COUNT(DISTINCT comment_id) AS unique_comments
FROM `<PROJECT_ID>.youtube_comments.comments`;

SELECT comment_id, sentiment_score, sentiment_magnitude
FROM `<PROJECT_ID>.youtube_comments.sentiment`
ORDER BY sentiment_score DESC
LIMIT 20;
```

### 6. Jenkins (optional)

Jenkins runs on a Compute Engine VM and executes the sentiment playbook. It logs in through the VM's **attached service account**, so no key file is needed. This also works when an organization policy blocks service account key creation (`iam.disableServiceAccountKeyCreation`).

**Create the VM and firewall rule:**

```bash
gcloud compute instances create jenkins-vm --zone us-central1-a --machine-type e2-medium \
  --image-family ubuntu-2204-lts --image-project ubuntu-os-cloud --tags jenkins \
  --service-account cloud-fn-sa@$PROJECT_ID.iam.gserviceaccount.com --scopes cloud-platform

gcloud compute firewall-rules create allow-jenkins-8080 --allow tcp:8080 \
  --target-tags jenkins --source-ranges <YOUR_IP>/32
```

**Install Jenkins** (connect with `gcloud compute ssh jenkins-vm --zone us-central1-a`):

```bash
sudo apt update && sudo apt install -y fontconfig openjdk-21-jre git ansible python3-pip

sudo mkdir -p /etc/apt/keyrings
sudo wget -O /etc/apt/keyrings/jenkins-keyring.asc https://pkg.jenkins.io/debian-stable/jenkins.io-2026.key
echo "deb [signed-by=/etc/apt/keyrings/jenkins-keyring.asc] https://pkg.jenkins.io/debian-stable binary/" | sudo tee /etc/apt/sources.list.d/jenkins.list > /dev/null
sudo apt update && sudo apt install -y jenkins
sudo systemctl enable --now jenkins
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
```

The repository signing key changes from time to time. If `apt update` shows a GPG error, take the current key URL from <https://pkg.jenkins.io/debian-stable/>.

**Create the job:** open `http://<VM_EXTERNAL_IP>:8080`, unlock Jenkins, install the suggested plugins, then *New Item > Pipeline > Pipeline script from SCM*, Git, this repository, branch `main`, script path `Jenkinsfile`. Click **Build Now**.

The Jenkinsfile sets the project, prints `gcloud auth list` (which shows `cloud-fn-sa`), and runs the sentiment playbook.


**Optional: build on every push.** In GitHub, go to *Settings > Webhooks > Add webhook*: payload URL `http://<VM_EXTERNAL_IP>:8080/github-webhook/`, content type `application/json`, **push events only**. In the Jenkins job, tick *Build Triggers > GitHub hook trigger for GITScm polling*. GitHub must be able to reach port 8080, so the firewall rule cannot be limited to your own IP while the webhook is in use.

![GitHub webhook deliveries](docs/images/github-webhook.png)

---

## Results

**Streaming job on Dataflow** (Pub/Sub → CleanText → BigQuery)

![Dataflow job graph](docs/images/dataflow-job.png)

**Airflow DAG** (`trigger_ingest >> pretrained_sentiment`)

![Airflow DAG](docs/images/airflow-dag.png)

**BigQuery**

| Tables | Cleaned comments | Sentiment scores |
|---|---|---|
| ![Tables](docs/images/bigquery-tables.png) | ![Comments](docs/images/bigquery-comments.png) | ![Sentiment](docs/images/bigquery-sentiment.png) |

**Jenkins CI**

| Build `SUCCESS` | Console output | Build started by a GitHub push |
|---|---|---|
| ![Build](docs/images/jenkins-build-success.png) | ![Console](docs/images/jenkins-console.png) | ![Webhook build](docs/images/jenkins-webhook-build.png) |

---

## Challenges and fixes

| Problem | Cause | Fix |
|---|---|---|
| Cloud Function build failed | The build service account had no roles | Granted the build roles through Terraform |
| Composer creation failed on the first apply | It started before its IAM roles existed | Added `depends_on` between the modules |
| Dataflow job rejected before starting | Workers ran as the default Compute account, which lacks Pub/Sub and Dataflow permissions | Set `service_account_email` to `cloud-fn-sa` in `pipeline.py` |
| Duplicate rows in BigQuery | Re-running the pipeline script launched additional streaming jobs | Cancel active jobs before starting a new one |
| Beam import error in Cloud Shell | An old `pyOpenSSL` conflicted with a newer `cryptography` | `pip install --user --upgrade pyOpenSSL` |
| Jenkins credential step could not be used | Organization policy blocks service account keys | Attached the service account to the VM and removed the key step from the Jenkinsfile |
| Jenkins install failed on apt | The tutorial used an outdated repository signing key | Used the current `debian-stable` repository and key |

---

## Known limitations

- **The source is polled hourly.** The YouTube API has no push mechanism, so the streaming stage processes each message within seconds of the hourly fetch.
- **No deduplication.** Each poll re-fetches the channel's latest comments and appends them again. In a test run, 44 unique comments were stored 57 times each.
- **`published_at` is processing time**, not the time the comment was posted.
- **The text cleaning removes emojis, digits and non-English letters**, which discards signal for sentiment analysis.
- **The sentiment task re-scores rows** and does not skip comments that already have a score.
- **No tests** for the Beam transform.

---

## Cleanup

Cloud Composer and a running Dataflow job are billed continuously, so clean up when you finish.

```bash
# 1. Cancel every active Dataflow job
for id in $(gcloud dataflow jobs list --region $REGION --status=active --format="value(JOB_ID)"); do
  gcloud dataflow jobs cancel $id --region $REGION
done

# 2. Remove what Terraform does not manage
gcloud functions delete yt-ingestion-fn --region $REGION
gcloud compute instances delete jenkins-vm --zone us-central1-a
gcloud compute firewall-rules delete allow-jenkins-8080

# 3. Destroy the Terraform resources
cd infra/envs/dev
terraform destroy -var="project_id=$PROJECT_ID" -var="region=$REGION"
```

If `destroy` stops on the BigQuery tables, set `deletion_protection = false` on both tables in `infra/modules/bigquery/main.tf`, run `terraform apply`, then destroy again.

To remove everything at once, delete the whole project: `gcloud projects delete $PROJECT_ID`.

---

## Roadmap

- [ ] Deduplicate on `comment_id` (a `MERGE` into the target table)
- [ ] Keep the original `publishedAt`, author and like count
- [ ] Score only comments that have no sentiment yet
- [ ] Store the YouTube key in **Secret Manager**
- [ ] Dead-letter table for malformed Pub/Sub messages
- [ ] Remote Terraform state and a `prod` environment
- [ ] Unit tests for the `CleanComment` transform and a CI workflow
- [ ] Dashboard (Looker Studio) on top of `sentiment`

---

## Author

**Ilham El Gharbi**, Data Engineer | Big Data, Cloud GCP & AI Agents
[GitHub](https://github.com/Ilhamelgharbi)
