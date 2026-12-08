import json
import os
import uuid
from datetime import datetime, timezone

import boto3

dynamodb = boto3.resource("dynamodb")
s3 = boto3.client("s3")

TABLE_NAME = os.environ.get("INCIDENTS_TABLE", "shopops-incidents")
BUCKET_NAME = os.environ["INCIDENTS_BUCKET"]


def lambda_handler(event, context):
    table = dynamodb.Table(TABLE_NAME)
    processed = []

    for record in event.get("Records", []):
        sns_msg = record.get("Sns", {})
        raw_message = sns_msg.get("Message", "{}")
        try:
            alarm = json.loads(raw_message)
        except json.JSONDecodeError:
            alarm = {"raw": raw_message}

        incident_id = str(uuid.uuid4())
        timestamp = datetime.now(timezone.utc).isoformat()

        item = {
            "id": incident_id,
            "timestamp": timestamp,
            "alarm_name": alarm.get("AlarmName", sns_msg.get("Subject", "unknown")),
            "new_state": alarm.get("NewStateValue", "UNKNOWN"),
            "reason": alarm.get("NewStateReason", str(alarm)),
            "region": alarm.get("Region", "us-east-1"),
        }

        table.put_item(Item=item)

        s3_key = f"incidents/{timestamp[:10]}/{incident_id}.json"
        s3.put_object(
            Bucket=BUCKET_NAME,
            Key=s3_key,
            Body=json.dumps(item, indent=2),
            ContentType="application/json",
        )
        processed.append({"id": incident_id, "s3_key": s3_key})

    return {"statusCode": 200, "processed": processed}
