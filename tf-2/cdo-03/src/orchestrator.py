import boto3
from datetime import datetime, timedelta
import json
import os
import urllib3
from extractor import FinOpsDataExtractor

class FinOpsOrchestrator:
    def __init__(self):
        self.http = urllib3.PoolManager()
        self.region = os.environ.get("AWS_REGION", "us-east-1")
        self.extractor = FinOpsDataExtractor(region_name=self.region)
        self.db_client = boto3.client("dynamodb", region_name=self.region)
        self.ec2_client = boto3.client("ec2", region_name=self.region)
        self.rds_client = boto3.client("rds", region_name=self.region)
        
        # Configuration from Environment Variables
        self.ai_endpoint = os.environ.get("AI_ENGINE_API_URL", "http://localhost:8000/v1/detect")
        self.slack_webhook = os.environ.get("SLACK_WEBHOOK_URL", "")
        self.environment = os.environ.get("ENVIRONMENT", "sandbox")
        self.audit_table = os.environ.get("AUDIT_TABLE_NAME", "finops-audit-trail")

    def run_pipeline(self, idempotency_key):
        """
        Main execution pipeline triggered by EventBridge cron.
        """
        print(f"Starting FinOps pipeline run. Idempotency Key: {idempotency_key}")
        
        # 1. Define time window (Last 24 hours)
        end_date = datetime.now().strftime("%Y-%m-%d")
        start_date = (datetime.now() - timedelta(days=1)).strftime("%Y-%m-%d")
        
        # 2. Extract and format cost data
        cost_records = self.extractor.get_cost_from_explorer(start_date, end_date)
        if not cost_records:
            print("No cost records retrieved or empty data.")
            return {"status": "SUCCESS", "message": "No cost data to analyze"}
            
        # 3. Call AI Anomaly Detection Engine (Docker container on Fargate)
        ai_response = self.call_ai_engine(cost_records)
        if not ai_response:
            print("Failed to get response from AI Engine.")
            return {"status": "FAILED", "message": "AI Engine Unreachable"}
            
        # 4. Process results
        anomalies = ai_response.get("anomalies", [])
        if not anomalies:
            print("No anomalies detected by AI Engine.")
            return {"status": "SUCCESS", "message": "No anomalies detected"}
            
        for anomaly in anomalies:
            squad = anomaly.get("squad", "Untagged")
            service = anomaly.get("service", "Unknown")
            cost_spike = anomaly.get("cost_spike", 0.0)
            confidence = anomaly.get("confidence", 0.0)
            recommendation = anomaly.get("recommendation", "Review resource utilization")
            resource_id = anomaly.get("resource_id", "")
            anomaly_type = anomaly.get("anomaly_type", "unknown")
            
            # Decision Matrix (Mentor feedback):
            # Direction 1: Well-defined patterns (runaway_usage, idle_resource) with high confidence (>= 80%) in Sandbox -> Auto-stop
            # Direction 2: Ambiguous patterns, low confidence (< 80%), or Prod environment -> Ignore auto-action, alert only
            AUTO_STOP_PATTERNS = ["runaway_usage", "idle_resource"]
            
            should_auto_stop = (
                (self.environment == "sandbox" or self.environment == "dev") and
                resource_id and
                anomaly_type in AUTO_STOP_PATTERNS and
                confidence >= 0.80
            )
            
            containment_action = "None (Prod/Staging dry-run only)"
            slack_status = "PENDING_APPROVAL"
            
            if should_auto_stop:
                containment_triggered = self.execute_containment(service, resource_id)
                if containment_triggered:
                    containment_action = f"Auto-Stopped/Tagged Resource {resource_id}"
                    slack_status = "AUTO_CONTAINED"
                else:
                    containment_action = f"Auto-stop failed for resource {resource_id}"
                    slack_status = "CONTAINMENT_FAILED"
            else:
                if (self.environment == "sandbox" or self.environment == "dev") and resource_id:
                    containment_action = f"Ignored auto-stop (Pattern: {anomaly_type}, Conf: {confidence:.2f})"
                else:
                    containment_action = "Manual review required (Production/No Resource ID)"
            
            # Send Slack notification with status based on decision matrix
            self.send_slack_alert(squad, service, cost_spike, confidence, recommendation, resource_id, slack_status, anomaly_type)
            
            # Log to Audit Trail
            self.log_audit_trail(idempotency_key, squad, service, cost_spike, confidence, containment_action)
            
        return {"status": "SUCCESS", "anomalies_processed": len(anomalies)}

    def call_ai_engine(self, cost_records):
        """
        Send POST request containing formatted cost records to the AI Engine Docker endpoint.
        """
        payload = {"records": cost_records}
        try:
            encoded_data = json.dumps(payload).encode("utf-8")
            response = self.http.request(
                "POST",
                self.ai_endpoint,
                body=encoded_data,
                headers={"Content-Type": "application/json"},
                timeout=5.0
            )
            if response.status == 200:
                return json.loads(response.data.decode("utf-8"))
            else:
                print(f"AI Engine returned status code: {response.status}")
                return None
        except Exception as e:
            print(f"Failed to communicate with AI Engine: {str(e)}")
            return None

    def send_slack_alert(self, squad, service, cost_spike, confidence, recommendation, resource_id, status="PENDING_APPROVAL", anomaly_type="unknown"):
        """
        Send a beautifully formatted alert to the designated Slack channel.
        In production, routing is split between Finance and Engineering channels.
        """
        if not self.slack_webhook:
            print("Slack Webhook URL is not configured. Alert payload:")
            print(f"Squad: {squad}, Service: {service}, Cost: ${cost_spike}, Status: {status}")
            return
            
        # Determine Status Text and Action Buttons based on Decision Matrix
        if status == "AUTO_CONTAINED":
            status_text = "*Status:* Auto-Stopped (Safe containment executed in Sandbox)"
            action_element = {
                "type": "button",
                "text": {
                    "type": "plain_text",
                    "text": "Rollback Auto-Stop"
                },
                "style": "primary",
                "value": f"rollback_{resource_id}"
            }
        elif status == "CONTAINMENT_FAILED":
            status_text = "*Status:* Action Failed (Auto-stop failed, manual intervention required)"
            action_element = {
                "type": "button",
                "text": {
                    "type": "plain_text",
                    "text": "Retry Containment Action"
                },
                "style": "danger",
                "value": f"retry_{resource_id}"
            }
        else:
            # PENDING_APPROVAL - Either production or low confidence/ignored pattern
            status_text = f"*Status:* Pending Approval (Pattern: {anomaly_type}, manual action required)"
            action_element = {
                "type": "button",
                "text": {
                    "type": "plain_text",
                    "text": "Approve Containment Action"
                },
                "style": "danger",
                "value": f"approve_{resource_id}"
            }

        # Slack Block Kit payload structure (No emojis as per rules)
        payload = {
            "blocks": [
                {
                    "type": "header",
                    "text": {
                        "type": "plain_text",
                        "text": "FINOPS ALERT: Cost Anomaly Detected"
                    }
                },
                {
                    "type": "section",
                    "fields": [
                        {"type": "mrkdwn", "text": f"*Squad Owner:*\n{squad}"},
                        {"type": "mrkdwn", "text": f"*AWS Service:*\n{service}"},
                        {"type": "mrkdwn", "text": f"*Cost Spike:*\n${cost_spike}/day"},
                        {"type": "mrkdwn", "text": f"*Confidence Score:*\n{confidence * 100:.1f}%"}
                    ]
                },
                {
                    "type": "section",
                    "text": {
                        "type": "mrkdwn",
                        "text": f"*Resource ID:*\n`{resource_id}`" if resource_id else "*Resource ID:*\nNot specified"
                    }
                },
                {
                    "type": "section",
                    "text": {
                        "type": "mrkdwn",
                        "text": f"*Anomaly Type:*\n{anomaly_type.replace('_', ' ').title()}"
                    }
                },
                {
                    "type": "section",
                    "text": {
                        "type": "mrkdwn",
                        "text": f"*Actionable Recommendation:*\n{recommendation}"
                    }
                },
                {
                    "type": "section",
                    "text": {
                        "type": "mrkdwn",
                        "text": status_text
                    }
                },
                {
                    "type": "actions",
                    "elements": [action_element]
                }
            ]
        }
        
        try:
            encoded_payload = json.dumps(payload).encode("utf-8")
            self.http.request(
                "POST",
                self.slack_webhook,
                body=encoded_payload,
                headers={"Content-Type": "application/json"}
            )
        except Exception as e:
            print(f"Failed to send Slack alert: {str(e)}")

    def execute_containment(self, service, resource_id):
        """
        Perform safe actions to stop the cost leak in sandbox.
        Strict boundaries: NEVER delete, NEVER modify IAM, and NEVER touch Prod.
        """
        try:
            if service == "AmazonEC2" or "ec2" in resource_id:
                # Stop EC2 instance
                self.ec2_client.stop_instances(InstanceIds=[resource_id])
                # Tag it
                self.ec2_client.create_tags(
                    Resources=[resource_id],
                    Tags=[{"Key": "FinOps_Action", "Value": "Auto_Stopped"}]
                )
                return True
                
            elif service == "AmazonRDS" or "rds" in resource_id:
                # Stop RDS DB Instance
                self.rds_client.stop_db_instance(DBInstanceIdentifier=resource_id)
                # Tag it
                self.rds_client.add_tags_to_resource(
                    ResourceName=resource_id,
                    Tags=[{"Key": "FinOps_Action", "Value": "Auto_Stopped"}]
                )
                return True
                
            else:
                # Generic fallback: tag resource for manual review
                print(f"No specific stop action defined for service {service}. Resource tagged for review.")
                return False
        except Exception as e:
            print(f"Failed to execute containment for {resource_id}: {str(e)}")
            return False

    def log_audit_trail(self, idempotency_key, squad, service, cost_spike, confidence, action_taken):
        """
        Log execution details to DynamoDB for audit purposes (SOC2 compliance).
        """
        try:
            timestamp = datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ")
            self.db_client.put_item(
                TableName=self.audit_table,
                Item={
                    "IdempotencyKey": {"S": idempotency_key},
                    "Timestamp": {"S": timestamp},
                    "Squad": {"S": squad},
                    "Service": {"S": service},
                    "CostSpike": {"N": str(cost_spike)},
                    "Confidence": {"N": str(confidence)},
                    "ActionTaken": {"S": action_taken}
                }
            )
        except Exception as e:
            print(f"Failed to write audit trail to DynamoDB: {str(e)}")

# AWS Lambda Handler entry point
def lambda_handler(event, context):
    orchestrator = FinOpsOrchestrator()
    # EventBridge can pass a unique detail ID to use as idempotency key
    idempotency_key = event.get("id", "manual_run_" + datetime.now().strftime("%Y%m%d%H%M%S"))
    return orchestrator.run_pipeline(idempotency_key)
