import json
import os
import math
import hashlib
import boto3

s3 = boto3.client("s3")
bedrock = boto3.client("bedrock-runtime", region_name=os.environ.get("AWS_REGION", "ap-northeast-2"))
DOCS_BUCKET = os.environ["DOCS_BUCKET"]

def local_embed(text, dim=256):
    vec = [0.0] * dim
    cleaned = "".join(text.lower().split())
    for i in range(max(1, len(cleaned) - 1)):
        gram = cleaned[i:i+2]
        h = int(hashlib.md5(gram.encode("utf-8")).hexdigest(), 16)
        vec[h % dim] += 1.0
    norm = math.sqrt(sum(v * v for v in vec)) or 1.0
    return [v / norm for v in vec]

def get_embedding(text):
    try:
        resp = bedrock.invoke_model(
            modelId="amazon.titan-embed-text-v2:0",
            body=json.dumps({"inputText": text, "dimensions": 256, "normalize": True})
        )
        body = json.loads(resp["body"].read())
        return body["embedding"], "bedrock-titan-v2"
    except Exception as e:
        print(f"[WARN] Bedrock embedding fallback: {e}")
        return local_embed(text), "local-ngram"

def lambda_handler(event, context):
    obj = s3.get_object(Bucket=DOCS_BUCKET, Key="club_docs.json")
    docs = json.loads(obj["Body"].read().decode("utf-8"))

    indexed_items = []
    embed_mode = "bedrock-titan-v2"
    for doc in docs:
        full_text = f"{doc['club']} | {doc['title']} | {doc['content']}"
        vec, mode = get_embedding(full_text)
        embed_mode = mode
        indexed_items.append({
            "id": doc["id"],
            "club": doc["club"],
            "title": doc["title"],
            "url": doc["url"],
            "content": doc["content"],
            "embedding": vec
        })

    payload = {"embed_mode": embed_mode, "items": indexed_items}
    s3.put_object(
        Bucket=DOCS_BUCKET,
        Key="club_vectors.json",
        Body=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        ContentType="application/json"
    )
    return {
        "statusCode": 200,
        "body": json.dumps({
            "status": "indexed",
            "count": len(indexed_items),
            "embed_mode": embed_mode
        }, ensure_ascii=False)
    }
