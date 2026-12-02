import json
import os
import math
import hashlib
import uuid
from datetime import datetime, timezone
import boto3

s3 = boto3.client("s3")
dynamodb = boto3.resource("dynamodb")
bedrock = boto3.client("bedrock-runtime", region_name=os.environ.get("AWS_REGION", "ap-northeast-2"))

DOCS_BUCKET = os.environ["DOCS_BUCKET"]
TABLE_NAME = os.environ["TABLE_NAME"]

def local_embed(text, dim=256):
    vec = [0.0] * dim
    cleaned = "".join(text.lower().split())
    for i in range(max(1, len(cleaned) - 1)):
        gram = cleaned[i:i+2]
        h = int(hashlib.md5(gram.encode("utf-8")).hexdigest(), 16)
        vec[h % dim] += 1.0
    norm = math.sqrt(sum(v * v for v in vec)) or 1.0
    return [v / norm for v in vec]

def embed_query(text, mode):
    if mode == "bedrock-titan-v2":
        resp = bedrock.invoke_model(
            modelId="amazon.titan-embed-text-v2:0",
            body=json.dumps({"inputText": text, "dimensions": 256, "normalize": True})
        )
        return json.loads(resp["body"].read())["embedding"]
    return local_embed(text)

def cosine_sim(a, b):
    dot = sum(x * y for x, y in zip(a, b))
    na = math.sqrt(sum(x * x for x in a)) or 1.0
    nb = math.sqrt(sum(y * y for y in b)) or 1.0
    return dot / (na * nb)

def generate_answer(question, contexts):
    context_text = "\n\n".join(
        [f"[{i+1}] 동아리: {c['club']}\n문서명: {c['title']}\n출처URL: {c['url']}\n내용: {c['content']}"
         for i, c in enumerate(contexts)]
    )
    system_prompt = (
        "너는 대학 동아리 안내 전문 RAG 챗봇이다. "
        "반드시 아래 제공된 [참고 문서]의 내용만을 근거로 한국어로 친절하고 간결하게 답변하라. "
        "참고 문서에 없는 내용은 절대 지어내지 말고 '제공된 동아리 안내 자료에서 해당 정보를 찾을 수 없습니다.'라고 답하라."
    )
    user_prompt = f"[참고 문서]\n{context_text}\n\n[학생 질문]\n{question}"

    candidate_models = [
        "apac.amazon.nova-lite-v1:0",
        "apac.anthropic.claude-3-haiku-20240307-v1:0",
        "anthropic.claude-3-haiku-20240307-v1:0"
    ]
    last_err = ""
    for model_id in candidate_models:
        try:
            resp = bedrock.converse(
                modelId=model_id,
                system=[{"text": system_prompt}],
                messages=[{"role": "user", "content": [{"text": user_prompt}]}],
                inferenceConfig={"maxTokens": 500, "temperature": 0.2}
            )
            return resp["output"]["message"]["content"][0]["text"], model_id
        except Exception as e:
            last_err = str(e)
            print(f"[WARN] Model {model_id} failed: {e}")

    # Bedrock 권한 미활성화 시에도 서비스 동작 확인용 근거 요약 반환
    summary_lines = [f"• **{c['club']}**: {c['content']}" for c in contexts]
    fallback = (
        "검색된 동아리 안내 문서를 바탕으로 정리한 내용입니다:\n\n"
        + "\n\n".join(summary_lines)
        + "\n\n(※ 자세한 신청은 아래 출처 URL을 참고해 주세요.)"
    )
    return fallback, f"grounded-fallback ({last_err[:60]})"

def lambda_handler(event, context):
    headers = {
        "Content-Type": "application/json",
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Headers": "Content-Type",
        "Access-Control-Allow-Methods": "POST,OPTIONS"
    }
    try:
        body = json.loads(event.get("body") or "{}")
        question = (body.get("question") or "").strip()
        session_id = body.get("session_id") or str(uuid.uuid4())

        if not question:
            return {"statusCode": 400, "headers": headers, "body": json.dumps({"error": "질문을 입력해 주세요."}, ensure_ascii=False)}

        vec_obj = s3.get_object(Bucket=DOCS_BUCKET, Key="club_vectors.json")
        store = json.loads(vec_obj["Body"].read().decode("utf-8"))
        embed_mode = store["embed_mode"]
        items = store["items"]

        q_vec = embed_query(question, embed_mode)
        scored = []
        for item in items:
            score = cosine_sim(q_vec, item["embedding"])
            scored.append((score, item))
        scored.sort(key=lambda x: x[0], reverse=True)

        threshold = 0.24 if embed_mode == "bedrock-titan-v2" else 0.08
        top_docs = [item | {"score": round(score, 3)} for score, item in scored[:2] if score >= threshold]

        if not top_docs:
            answer = "제공된 동아리 안내 자료에서 해당 정보를 찾을 수 없습니다. 총동아리연합회 공식 채널이나 각 동아리 SNS로 문의해 주세요."
            model_used = "no-context-guard"
            sources = []
        else:
            answer, model_used = generate_answer(question, top_docs)
            sources = [
                {"club": d["club"], "title": d["title"], "url": d["url"], "score": d["score"]}
                for d in top_docs
            ]

        table = dynamodb.Table(TABLE_NAME)
        table.put_item(Item={
            "session_id": session_id,
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "question": question,
            "answer": answer,
            "model_used": model_used
        })

        return {
            "statusCode": 200,
            "headers": headers,
            "body": json.dumps({
                "session_id": session_id,
                "answer": answer,
                "sources": sources,
                "meta": {"embed_mode": embed_mode, "model_used": model_used}
            }, ensure_ascii=False)
        }
    except Exception as e:
        print(f"[ERROR] {e}")
        return {
            "statusCode": 500,
            "headers": headers,
            "body": json.dumps({"error": f"서버 처리 중 오류 발생: {str(e)}"}, ensure_ascii=False)
        }
