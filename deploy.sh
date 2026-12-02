#!/usr/bin/env bash
set -euo pipefail

REGION="ap-northeast-2"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
DOCS_BUCKET="univ-club-docs-${ACCOUNT_ID}"
WEB_BUCKET="univ-club-web-yc"
ROLE_NAME="club-rag-mvp-lambda-role"
TABLE_NAME="ClubChatHistory"
INGEST_FN="club-rag-ingest"
CHAT_FN="club-rag-chat"
API_NAME="club-rag-mvp-api"

echo "=== [1/7] 작업 디렉토리 및 샘플 동아리 문서 생성 ==="
mkdir -p backend/ingest backend/chat_api frontend data

cat << 'EOF' > data/club_docs.json
[
  {
    "id": "club-01",
    "club": "코딧(CODIT) - 중앙 IT 개발 동아리",
    "title": "2026학년도 코딧 신입 부원 모집 요강",
    "url": "https://univ-clubs.example.ac.kr/codit/recruit-2026",
    "content": "코딧(CODIT)은 웹·앱 서비스 개발과 AI 프로젝트를 함께 진행하는 중앙 IT 동아리입니다. 비전공자 및 코딩 초보자도 지원 가능하며, 기초 파이썬과 HTML/JS 스터디를 첫 4주간 운영합니다. 정기 모임은 매주 목요일 오후 6시 공학관 302호에서 진행됩니다. 학기당 회비는 20,000원이며, 지원 마감일은 3월 15일 자정입니다. 서류 접수 후 3월 18일 비대면 온라인 면접을 진행합니다."
  },
  {
    "id": "club-02",
    "club": "사운드웨이브 - 중앙 락 밴드 동아리",
    "title": "사운드웨이브 신입 기수 오디션 및 활동 안내",
    "url": "https://univ-clubs.example.ac.kr/soundwave/audition",
    "content": "사운드웨이브는 보컬, 기타, 베이스, 드럼, 키보드 파트로 구성된 중앙 밴드 동아리입니다. 오디션 자유곡 1곡(2분 내외)을 준비해야 하며 곡 장르 제한은 없습니다. 오디션 일정은 3월 20일 오후 5시 학생회관 지하 합주실 B104호입니다. 정기 합주는 주 1회(팀별 조율) 진행되며, 합주실 장비 유지비를 포함한 학기당 회비는 35,000원입니다. 매년 5월 대동제와 11월 정기 공연을 개최합니다."
  },
  {
    "id": "club-03",
    "club": "따숨 - 교내 연합 봉사 동아리",
    "title": "따숨 2026 연간 봉사 활동 계획서",
    "url": "https://univ-clubs.example.ac.kr/ddasum/plan",
    "content": "따숨은 지역 아동센터 학습 멘토링, 유기견 보호소 봉사, 연탄 나눔 등을 진행하는 중앙 봉사 동아리입니다. 주요 활동은 매월 둘째·넷째 주 토요일 오전에 진행되어 주말 활동이 가능한 학생에게 적합합니다. 별도 면접 없이 선착순 40명 지원으로 가입되며, 1365 자원봉사 시간 인증이 가능합니다. 학기 회비는 15,000원이며, 가입 신청 마감은 3월 14일입니다."
  },
  {
    "id": "club-04",
    "club": "프레임(FRAME) - 사진·영상 제작 동아리",
    "title": "프레임 신입 부원 모집 공고 및 장비 대여 규정",
    "url": "https://univ-clubs.example.ac.kr/frame/notice",
    "content": "프레임은 필름 사진 출사와 단편 영상 제작을 함께하는 예술 분과 동아리입니다. 개인 카메라가 없어도 동아리방에 구비된 미러리스 카메라와 필름 카메라를 무료로 대여할 수 있습니다. 정기 출사는 매주 수요일 오후 4시 또는 격주 일요일에 진행됩니다. 회비는 학기당 25,000원(필름 인화비 일부 지원 포함)이며, 지원 시 본인이 찍은 사진 3장(스마트폰 촬영 가능)을 포트폴리오로 제출합니다."
  },
  {
    "id": "club-05",
    "club": "총동아리연합회",
    "title": "교내 중앙동아리 가입 및 중복 가입 규정집",
    "url": "https://univ-clubs.example.ac.kr/union/rules",
    "content": "재학생과 휴학생 모두 교내 중앙동아리에 지원할 수 있으며, 최대 3개 동아리까지 중복 가입이 허용됩니다. 단, 동아리 박람회 기간(3월 10일~3월 12일, 중앙광장)에 현장 부스를 방문하면 각 동아리 운영진에게 직접 상담받을 수 있습니다. 회비 환불은 가입 후 14일 이내 활동 미참여 시 전액 환불이 원칙입니다."
  }
]
EOF

echo "=== [2/7] S3 문서 버킷 및 DynamoDB 테이블 생성 ==="
if ! aws s3api head-bucket --bucket "$DOCS_BUCKET" 2>/dev/null; then
  aws s3api create-bucket \
    --bucket "$DOCS_BUCKET" \
    --region "$REGION" \
    --create-bucket-configuration LocationConstraint="$REGION" >/dev/null
  aws s3api put-public-access-block \
    --bucket "$DOCS_BUCKET" \
    --public-access-block-configuration "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"
fi
aws s3 cp data/club_docs.json "s3://${DOCS_BUCKET}/club_docs.json" >/dev/null

if ! aws dynamodb describe-table --table-name "$TABLE_NAME" --region "$REGION" >/dev/null 2>&1; then
  aws dynamodb create-table \
    --table-name "$TABLE_NAME" \
    --attribute-definitions AttributeName=session_id,AttributeType=S AttributeName=timestamp,AttributeType=S \
    --key-schema AttributeName=session_id,KeyType=HASH AttributeName=timestamp,KeyType=RANGE \
    --billing-mode PAY_PER_REQUEST \
    --region "$REGION" >/dev/null
  aws dynamodb wait table-exists --table-name "$TABLE_NAME" --region "$REGION"
fi

echo "=== [3/7] IAM Lambda 실행 역할 생성 및 권한 연결 ==="
cat << 'EOF' > /tmp/trust-policy.json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": { "Service": "lambda.amazonaws.com" },
      "Action": "sts:AssumeRole"
    }
  ]
}
EOF

cat << EOF > /tmp/lambda-policy.json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:PutObject", "s3:ListBucket"],
      "Resource": ["arn:aws:s3:::${DOCS_BUCKET}", "arn:aws:s3:::${DOCS_BUCKET}/*"]
    },
    {
      "Effect": "Allow",
      "Action": ["dynamodb:PutItem", "dynamodb:Query"],
      "Resource": "arn:aws:dynamodb:${REGION}:${ACCOUNT_ID}:table/${TABLE_NAME}"
    },
    {
      "Effect": "Allow",
      "Action": ["bedrock:InvokeModel", "bedrock:Converse"],
      "Resource": "*"
    }
  ]
}
EOF

if ! aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  aws iam create-role --role-name "$ROLE_NAME" --assume-role-policy-document file:///tmp/trust-policy.json >/dev/null
fi
aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole
aws iam put-role-policy --role-name "$ROLE_NAME" --policy-name club-rag-mvp-inline --policy-document file:///tmp/lambda-policy.json

ROLE_ARN=$(aws iam get-role --role-name "$ROLE_NAME" --query Role.Arn --output text)
echo "IAM 권한 전파 대기 (12초)..."
sleep 12

echo "=== [4/7] Lambda 함수 코드 작성 및 배포 ==="
cat << 'EOF' > backend/ingest/lambda_function.py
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
EOF

cat << 'EOF' > backend/chat_api/lambda_function.py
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
EOF

(cd backend/ingest && zip -q /tmp/ingest.zip lambda_function.py)
(cd backend/chat_api && zip -q /tmp/chat.zip lambda_function.py)

if aws lambda get-function --function-name "$INGEST_FN" --region "$REGION" >/dev/null 2>&1; then
  aws lambda update-function-code --function-name "$INGEST_FN" --zip-file fileb:///tmp/ingest.zip --region "$REGION" >/dev/null
else
  aws lambda create-function \
    --function-name "$INGEST_FN" \
    --runtime python3.12 \
    --role "$ROLE_ARN" \
    --handler lambda_function.lambda_handler \
    --zip-file fileb:///tmp/ingest.zip \
    --timeout 30 \
    --environment "Variables={DOCS_BUCKET=${DOCS_BUCKET}}" \
    --region "$REGION" >/dev/null
fi

if aws lambda get-function --function-name "$CHAT_FN" --region "$REGION" >/dev/null 2>&1; then
  aws lambda update-function-code --function-name "$CHAT_FN" --zip-file fileb:///tmp/chat.zip --region "$REGION" >/dev/null
else
  aws lambda create-function \
    --function-name "$CHAT_FN" \
    --runtime python3.12 \
    --role "$ROLE_ARN" \
    --handler lambda_function.lambda_handler \
    --zip-file fileb:///tmp/chat.zip \
    --timeout 30 \
    --environment "Variables={DOCS_BUCKET=${DOCS_BUCKET},TABLE_NAME=${TABLE_NAME}}" \
    --region "$REGION" >/dev/null
fi

aws lambda wait function-active --function-name "$INGEST_FN" --region "$REGION"
aws lambda wait function-active --function-name "$CHAT_FN" --region "$REGION"

echo "=== [5/7] 문서 임베딩 및 벡터 인덱스 생성 실행 ==="
aws lambda invoke --function-name "$INGEST_FN" --region "$REGION" /tmp/ingest_result.json >/dev/null
cat /tmp/ingest_result.json
echo ""

echo "=== [6/7] API Gateway (HTTP API) 생성 및 Lambda 연결 ==="
EXISTING_API_ID=$(aws apigatewayv2 get-apis --region "$REGION" --query "Items[?Name=='${API_NAME}'].ApiId | [0]" --output text)
if [ "$EXISTING_API_ID" != "None" ] && [ -n "$EXISTING_API_ID" ]; then
  API_ID="$EXISTING_API_ID"
else
  API_ID=$(aws apigatewayv2 create-api \
    --name "$API_NAME" \
    --protocol-type HTTP \
    --cors-configuration '{"AllowOrigins":["*"],"AllowMethods":["POST","OPTIONS"],"AllowHeaders":["content-type"]}' \
    --region "$REGION" \
    --query ApiId --output text)

  CHAT_ARN=$(aws lambda get-function --function-name "$CHAT_FN" --region "$REGION" --query Configuration.FunctionArn --output text)
  INTEGRATION_ID=$(aws apigatewayv2 create-integration \
    --api-id "$API_ID" \
    --integration-type AWS_PROXY \
    --integration-uri "$CHAT_ARN" \
    --payload-format-version 2.0 \
    --region "$REGION" \
    --query IntegrationId --output text)

  aws apigatewayv2 create-route \
    --api-id "$API_ID" \
    --route-key "POST /chat" \
    --target "integrations/${INTEGRATION_ID}" \
    --region "$REGION" >/dev/null

  aws apigatewayv2 create-stage \
    --api-id "$API_ID" \
    --stage-name '$default' \
    --auto-deploy \
    --region "$REGION" >/dev/null

  aws lambda add-permission \
    --function-name "$CHAT_FN" \
    --statement-id "apigw-invoke-$(date +%s)" \
    --action lambda:InvokeFunction \
    --principal apigateway.amazonaws.com \
    --source-arn "arn:aws:execute-api:${REGION}:${ACCOUNT_ID}:${API_ID}/*/*/chat" \
    --region "$REGION" >/dev/null
fi

API_ENDPOINT="https://${API_ID}.execute-api.${REGION}.amazonaws.com"
echo "생성된 API URL: ${API_ENDPOINT}/chat"

echo "=== [7/7] 웹 챗봇 UI(index.html) 생성 및 2주차 S3·CloudFront 배포 ==="
cat << 'EOF' > frontend/index.html
<!DOCTYPE html>
<html lang="ko">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>대학 동아리 안내 RAG 챗봇</title>
  <style>
    * { box-sizing: border-box; }
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: #f3f5f9; margin: 0; padding: 24px 12px; color: #1f2937; }
    .app { max-width: 760px; margin: 0 auto; background: #fff; border-radius: 16px; box-shadow: 0 6px 24px rgba(0,0,0,0.08); overflow: hidden; display: flex; flex-direction: column; height: 86vh; }
    header { background: #1e3a8a; color: #fff; padding: 18px 24px; }
    header h1 { margin: 0; font-size: 20px; }
    header p { margin: 6px 0 0; font-size: 13px; color: #dbeafe; }
    .samples { display: flex; flex-wrap: wrap; gap: 8px; padding: 12px 20px; background: #f8fafc; border-bottom: 1px solid #e5e7eb; }
    .chip { background: #eff6ff; color: #1d4ed8; border: 1px solid #bfdbfe; border-radius: 999px; padding: 6px 12px; font-size: 12px; cursor: pointer; }
    .chip:hover { background: #dbeafe; }
    #chat { flex: 1; overflow-y: auto; padding: 20px; display: flex; flex-direction: column; gap: 14px; }
    .msg { max-width: 85%; padding: 12px 16px; border-radius: 14px; line-height: 1.55; font-size: 14px; white-space: pre-wrap; }
    .user { align-self: flex-end; background: #2563eb; color: #fff; border-bottom-right-radius: 4px; }
    .bot { align-self: flex-start; background: #f1f5f9; color: #111827; border-bottom-left-radius: 4px; }
    .sources { margin-top: 10px; padding-top: 10px; border-top: 1px dashed #cbd5e1; display: flex; flex-direction: column; gap: 6px; }
    .source-card { background: #fff; border: 1px solid #e2e8f0; border-radius: 8px; padding: 8px 10px; font-size: 12px; }
    .source-card a { color: #2563eb; text-decoration: none; word-break: break-all; }
    .source-card a:hover { text-decoration: underline; }
    .meta { margin-top: 6px; font-size: 11px; color: #64748b; }
    form { display: flex; gap: 8px; padding: 14px 20px; border-top: 1px solid #e5e7eb; background: #fff; }
    input { flex: 1; padding: 12px 14px; border: 1px solid #cbd5e1; border-radius: 10px; font-size: 14px; outline: none; }
    input:focus { border-color: #2563eb; }
    button[type="submit"] { background: #2563eb; color: #fff; border: none; padding: 0 20px; border-radius: 10px; font-weight: 600; cursor: pointer; }
    button[type="submit"]:disabled { background: #93c5fd; cursor: not-allowed; }
  </style>
</head>
<body>
  <div class="app">
    <header>
      <h1>🎓 대학 동아리 안내 RAG 챗봇 (MVP)</h1>
      <p>교내 중앙동아리 모집 요강·회칙을 검색해 근거 기반 답변과 원문 출처 URL을 안내합니다.</p>
    </header>
    <div class="samples">
      <button class="chip" onclick="askSample('코딩 초보도 지원할 수 있는 IT 동아리랑 회비 알려줘')">💻 코딩 초보 IT 동아리</button>
      <button class="chip" onclick="askSample('밴드 동아리 오디션 일정이랑 곡 제한 있어?')">🎸 밴드 오디션 일정</button>
      <button class="chip" onclick="askSample('주말에 활동하는 봉사 동아리 추천해줘')">🤝 주말 봉사 동아리</button>
      <button class="chip" onclick="askSample('동아리 최대 몇 개까지 중복 가입 가능해?')">📋 중복 가입 규정</button>
      <button class="chip" onclick="askSample('교내 수영 동아리 모집 일정 알려줘')">🚫 없는 정보 테스트</button>
    </div>
    <div id="chat">
      <div class="msg bot">안녕하세요! 교내 동아리 모집 요강, 회비, 오디션 일정, 가입 규정 등 궁금한 내용을 질문해 주세요.</div>
    </div>
    <form id="form">
      <input id="input" type="text" placeholder="예: 코딩 초보도 들어갈 수 있는 IT 동아리 알려줘" autocomplete="off" required />
      <button id="btn" type="submit">전송</button>
    </form>
  </div>
  <script>
    const API_URL = "__API_ENDPOINT__/chat";
    const sessionId = "sess-" + Math.random().toString(36).slice(2, 10);
    const chatEl = document.getElementById("chat");
    const formEl = document.getElementById("form");
    const inputEl = document.getElementById("input");
    const btnEl = document.getElementById("btn");

    function appendMsg(role, text, sources = [], meta = null) {
      const div = document.createElement("div");
      div.className = "msg " + role;
      div.textContent = text;
      if (sources && sources.length > 0) {
        const sBox = document.createElement("div");
        sBox.className = "sources";
        sources.forEach((s, idx) => {
          const card = document.createElement("div");
          card.className = "source-card";
          card.innerHTML = `<strong>[출처 ${idx + 1}] ${s.club}</strong> (유사도: ${s.score})<br/>문서: ${s.title}<br/>URL: <a href="${s.url}" target="_blank" rel="noopener">${s.url}</a>`;
          sBox.appendChild(card);
        });
        div.appendChild(sBox);
      }
      if (meta) {
        const m = document.createElement("div");
        m.className = "meta";
        m.textContent = `검색: ${meta.embed_mode} · 생성: ${meta.model_used}`;
        div.appendChild(m);
      }
      chatEl.appendChild(div);
      chatEl.scrollTop = chatEl.scrollHeight;
      return div;
    }

    async function sendQuestion(q) {
      appendMsg("user", q);
      const loading = appendMsg("bot", "관련 동아리 문서를 검색하고 답변을 생성 중입니다...");
      btnEl.disabled = true;
      try {
        const res = await fetch(API_URL, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ question: q, session_id: sessionId })
        });
        const data = await res.json();
        loading.remove();
        if (!res.ok) throw new Error(data.error || "API 오류");
        appendMsg("bot", data.answer, data.sources, data.meta);
      } catch (err) {
        loading.textContent = "오류가 발생했습니다: " + err.message;
      } finally {
        btnEl.disabled = false;
        inputEl.focus();
      }
    }

    function askSample(q) {
      inputEl.value = q;
      sendQuestion(q);
      inputEl.value = "";
    }

    formEl.addEventListener("submit", (e) => {
      e.preventDefault();
      const q = inputEl.value.trim();
      if (!q) return;
      inputEl.value = "";
      sendQuestion(q);
    });
  </script>
</body>
</html>
EOF

sed -i "s|__API_ENDPOINT__|${API_ENDPOINT}|g" frontend/index.html

if aws s3api head-bucket --bucket "$WEB_BUCKET" 2>/dev/null; then
  aws s3 cp frontend/index.html "s3://${WEB_BUCKET}/index.html" --content-type "text/html; charset=utf-8" >/dev/null
  DIST_ID=$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?Origins.Items[?contains(DomainName, '${WEB_BUCKET}')]].Id | [0]" \
    --output text 2>/dev/null || echo "None")
  if [ "$DIST_ID" != "None" ] && [ -n "$DIST_ID" ]; then
    aws cloudfront create-invalidation --distribution-id "$DIST_ID" --paths "/index.html" "/" >/dev/null
    echo "CloudFront(${DIST_ID}) 캐시 무효화 요청 완료!"
  fi
else
  echo "[안내] 기존 버킷(${WEB_BUCKET})을 찾지 못했습니다. 2주차 S3 버킷명을 확인해 수동 업로드하세요."
fi

echo ""
echo "=== 배포 완료! API 동작 테스트 실행 ==="
curl -s -X POST "${API_ENDPOINT}/chat" \
  -H "Content-Type: application/json" \
  -d '{"question":"코딩 초보도 지원 가능한 IT 동아리랑 회비 알려줘"}' | python3 -m json.tool

echo ""
echo "=================================================="
echo "✅ 백엔드 API URL : ${API_ENDPOINT}/chat"
echo "✅ 웹 서비스 URL  : https://d1ov0bshzdiy5i.cloudfront.net"
echo "=================================================="
