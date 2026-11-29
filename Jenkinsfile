pipeline {
    agent any

    environment {
        PROJECT_ID = 'yt-comments-sentiment-7421'
    }

    stages {
        stage('Checkout SCM') {
            steps {
                checkout scm
            }
        }

        stage('Run Sentiment Analysis') {
            steps {
                // The VM's attached service account (cloud-fn-sa) provides the credentials.
                // No key file is used because the organization policy
                // iam.disableServiceAccountKeyCreation blocks key creation.
                sh '''
                echo "Setting GCP project..."
                gcloud config set project $PROJECT_ID

                echo "Verifying credentials..."
                gcloud auth list

                echo "Running Ansible playbook..."
                ansible-playbook -i ansible/inventory ansible/playbooks/run_pretrained_sentiment.yml
                '''
            }
        }
    }
}