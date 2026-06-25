import boto3
from datetime import datetime, timedelta
import json
import os

class FinOpsDataExtractor:
    def __init__(self, region_name="us-east-1"):
        self.ce_client = boto3.client("ce", region_name=region_name)
        self.athena_client = boto3.client("athena", region_name=region_name)
        
    def get_cost_from_explorer(self, start_date, end_date, squad_tag_key="user:squad"):
        """
        Pull cost data from Cost Explorer API grouped by Service and Squad Tag.
        Note: Cost Explorer API calls cost $0.01 per request.
        """
        try:
            response = self.ce_client.get_cost_and_usage(
                TimePeriod={
                    "Start": start_date,
                    "End": end_date
                },
                Granularity="DAILY",
                Metrics=["UnblendedCost"],
                GroupBy=[
                    {"Type": "DIMENSION", "Key": "SERVICE"},
                    {"Type": "TAG", "Key": squad_tag_key}
                ]
            )
            return self._format_ce_response(response, squad_tag_key)
        except Exception as e:
            print(f"Error calling Cost Explorer API: {str(e)}")
            return []

    def get_cost_from_athena(self, database, table, output_s3_bucket, start_date, end_date):
        """
        Execute SQL query on Athena to extract cost data from CUR files on S3.
        This is the cost-efficient alternative to Cost Explorer.
        """
        query = f"""
            SELECT 
                line_item_resource_id,
                line_item_product_code,
                resource_tags_user_squad,
                sum(line_item_unblended_cost) as total_cost
            FROM "{database}"."{table}"
            WHERE 
                line_item_usage_start_date >= CAST('{start_date}' AS TIMESTAMP)
                AND line_item_usage_end_date <= CAST('{end_date}' AS TIMESTAMP)
            GROUP BY 
                line_item_resource_id, 
                line_item_product_code, 
                resource_tags_user_squad
            HAVING sum(line_item_unblended_cost) > 0
        """
        
        try:
            # Start query execution
            response = self.athena_client.start_query_execution(
                QueryString=query,
                QueryExecutionContext={"Database": database},
                ResultConfiguration={"OutputLocation": f"s3://{output_s3_bucket}/query-results/"}
            )
            query_execution_id = response["QueryExecutionId"]
            return query_execution_id
        except Exception as e:
            print(f"Error starting Athena query: {str(e)}")
            return None

    def _format_ce_response(self, ce_response, squad_tag_key):
        """
        Format the raw Cost Explorer response into a standardized JSON list 
        matching the expected input schema for the AI Anomaly Detection Engine.
        """
        formatted_records = []
        
        for time_period in ce_response.get("ResultsByTime", []):
            time_start = time_period.get("TimePeriod", {}).get("Start")
            
            for group in time_period.get("Groups", []):
                keys = group.get("Keys", [])
                service = keys[0] if len(keys) > 0 else "UnknownService"
                
                # Tag keys in group are formatted as "tag_key$tag_val"
                raw_tag = keys[1] if len(keys) > 1 else ""
                squad = raw_tag.split("$")[1] if "$" in raw_tag else "Untagged"
                
                metrics = group.get("Metrics", {})
                cost_val = float(metrics.get("UnblendedCost", {}).get("Amount", 0.0))
                
                formatted_records.append({
                    "date": time_start,
                    "squad": squad,
                    "service": service,
                    "cost": cost_val
                })
                
        return formatted_records

# Example usage for local testing
if __name__ == "__main__":
    extractor = FinOpsDataExtractor()
    # Mocking execution dates
    end = datetime.now().strftime("%Y-%m-%d")
    start = (datetime.now() - timedelta(days=7)).strftime("%Y-%m-%d")
    
    print(f"Testing extraction from {start} to {end}...")
    # Uncomment below to run if AWS credentials are set up
    # data = extractor.get_cost_from_explorer(start, end)
    # print(json.dumps(data, indent=2))
