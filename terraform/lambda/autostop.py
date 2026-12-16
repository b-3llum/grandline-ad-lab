"""Nightly auto-stop for the lab.

Stops every running EC2 instance tagged project=<PROJECT> in this region, so a
lab left on overnight does not burn credits. Triggered by an EventBridge cron
(see lambda_autostop.tf). Safe to run when nothing is running (no-op).
"""
import os
import boto3

PROJECT = os.environ.get("PROJECT", "grandline-lab")
ec2 = boto3.client("ec2")


def handler(event, _context):
    resp = ec2.describe_instances(
        Filters=[
            {"Name": "tag:project", "Values": [PROJECT]},
            {"Name": "instance-state-name", "Values": ["running", "pending"]},
        ]
    )
    ids = [
        i["InstanceId"]
        for r in resp["Reservations"]
        for i in r["Instances"]
    ]
    if not ids:
        print(f"no running project={PROJECT} instances; nothing to stop")
        return {"stopped": []}

    ec2.stop_instances(InstanceIds=ids)
    print(f"stopping {len(ids)} instance(s): {ids}")
    return {"stopped": ids}
