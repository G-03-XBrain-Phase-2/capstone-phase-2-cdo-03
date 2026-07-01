# Security Design - Task Force 2 - CDO cdo-03

Tài liệu này trình bày chi tiết thiết kế bảo mật hạ tầng (Security Architecture Design) cho hệ thống FinOps Watch do nhóm CDO cdo-03 triển khai. Thiết kế này tập trung vào việc bảo vệ mạng, kiểm soát truy cập (IAM), quản lý bí mật (Secrets), mã hóa dữ liệu, nhật ký kiểm toán (Audit Trail) và các điểm đối soát tuân thủ chuẩn SOC2 Type II và GDPR. Toàn bộ thiết kế tuân thủ nguyên tắc không sử dụng máy chủ công khai và cô lập hoàn toàn môi trường tính toán nhạy cảm.

---

## 1. Network Security (An ninh mạng)

Hạ tầng FinOps Watch được thiết kế trên mô hình mạng an toàn, tuân thủ nguyên tắc cách ly và tối thiểu hóa diện tấn công (minimizing attack surface). Toàn bộ tài nguyên xử lý dữ liệu và AI Engine được đặt trong mạng riêng tư (Private Subnets) và chỉ kết nối ra ngoài thông qua các cổng kiểm soát. Đặc biệt, VPC được thiết kế theo mô hình **Zero-NAT** để loại bỏ chi phí NAT Gateway và giảm thiểu tối đa rủi ro bảo mật.

### 1.1 Network Diagram

Sơ đồ mạng dưới đây biểu diễn cấu trúc VPC, sự phân bổ các Subnet và luồng đi của dữ liệu:

```mermaid
graph TD
    subgraph "AWS Cloud (ap-southeast-1)"
        subgraph "VPC tf-2-cdo-03 (10.0.0.0/16)"
            subgraph "Private Subnets (10.0.10.0/24, 10.0.11.0/24)"
                Orchestrator[Lambda Orchestrator]
                AIEngine[ECS Fargate Tasks]
            end

            VPCE[VPC Endpoints Interface/Gateway]
        end

        Lambda_Alert[Lambda Alert Processor - Non-VPC]
        APIGW_Public[Public API Gateway]
        SQS[SQS Queue]
        DynamoDB[(DynamoDB Audit Trail & Platform Cache)]
        Athena[Amazon Athena]
        S3_CUR[(S3 CUR Bucket)]
        ECR[Amazon ECR]
    end

    Slack[Slack Workspace]

    Orchestrator -->|1. Query CUR| VPCE --> Athena & S3_CUR
    Orchestrator -->|2. HTTP POST (Port 8080)| AIEngine
    AIEngine -->|3. HTTP Response| Orchestrator
    Orchestrator -->|4. Log Audit & Cache| VPCE --> DynamoDB
    Orchestrator -->|5. Send Alert Msg| VPCE --> SQS
    SQS -->|6. Trigger| Lambda_Alert
    Lambda_Alert -->|7. Post Alert| Slack

    Slack -->|8. Callback Click| APIGW_Public -->|9. Forward Callback| Orchestrator
    Orchestrator -->|10. Assume Role & Stop/Tag| Dev_Account[("Dev Account Resources")]
```

### 1.2 Security Groups

Chúng tôi áp dụng quy tắc chặn hoàn toàn mặc định (Default Deny All) và chỉ mở các cổng giao tiếp thực sự cần thiết thông qua Security Groups:

| SG Name | Inbound (Chiều vào) | Outbound (Chiều ra) | Attached To (Gắn vào) | Justification (Lý do cấu hình) |
|---|---|---|---|---|
| `tf-2-cdo-03-orchestrator-sg` | Không nhận kết nối trực tiếp (Lambda được kích hoạt bởi EventBridge) | *Port 8080 to `tf-2-ai-engine-sg`<br>* Port 443 to `vpc-endpoints-sg` | AWS Lambda Orchestrator | Chỉ cho phép Lambda gọi API của AI Engine trực tiếp trên cổng 8080 và truy cập dịch vụ AWS qua VPC Endpoints. |
| `tf-2-ai-engine-sg` | Port 8080 từ `orchestrator-sg` | Port 443 to `vpc-endpoints-sg` | ECS Fargate Tasks (AI Engine) | Chỉ tiếp nhận yêu cầu phân tích trực tiếp từ Lambda Orchestrator. Mọi chiều đi ra ngoài đều phải qua VPC Endpoints. |
| `tf-2-cdo-03-vpc-endpoints-sg` | Port 443 từ `orchestrator-sg` và `tf-2-ai-engine-sg` | Không có (None) | VPC Interface Endpoints (ECR, SQS, CloudWatch logs, Athena, STS, Bedrock Runtime) | Cho phép các tài nguyên trong Private Subnet kết nối an toàn tới các dịch vụ AWS thông qua Private IP nội bộ. |

### 1.3 VPC Endpoints & Zero-NAT Routing

Để loại bỏ hoàn toàn NAT Gateway và bảo vệ luồng dữ liệu nhạy cảm, hệ thống triển khai các VPC Endpoints đặc thù:

1. **VPC Gateway Endpoint cho Amazon S3 & DynamoDB:** Định tuyến toàn bộ lưu lượng truy cập từ Lambda/Athena tới S3 CUR Bucket và DynamoDB hoàn toàn qua mạng nội bộ của AWS, không đi qua NAT Gateway và không phát sinh chi phí.
2. **Loại bỏ execute-api VPC Endpoint:** ECS Fargate AI Engine không gọi API Gateway ở runtime mà trả kết quả phân tích trực tiếp qua HTTP response đồng bộ cho Lambda Orchestrator, do đó loại bỏ hoàn toàn execute-api endpoint để tiết kiệm chi phí.
3. **VPC Interface Endpoint cho ECR, Athena, STS, Bedrock Runtime, CloudWatch logs, SQS:** Cho phép các tài nguyên private thực hiện pull image, truy vấn Athena, Assume Role chéo tài khoản, gọi Bedrock LLM và ghi logs hoàn toàn nội bộ trong AWS backbone network.
4. **Tối ưu hóa Secrets Manager Endpoint:** Secrets Manager VPC Endpoint bị loại bỏ để tiết kiệm chi phí cố định. Các tài nguyên trong VPC (như Fargate AI Engine) không cần gọi Secrets Manager do sử dụng cơ chế IAM Roles để phân quyền trực tiếp lên S3/DynamoDB, loại bỏ hoàn toàn việc sử dụng mật khẩu tĩnh. Chỉ có các Lambda Non-VPC (alert-processor, delete-resource) chạy ngoài VPC mới truy cập Secrets Manager qua internet công cộng (miễn phí, không tốn endpoint).

---

## 2. IAM & Access Control (Quản lý định danh và truy cập)

Nguyên tắc đặc quyền tối thiểu (Least Privilege Access) được áp dụng chặt chẽ cho toàn bộ các IAM Roles và Policies trong hệ thống. Chúng tôi phân ranh giới rõ ràng giữa các quyền thao tác trên môi trường Sandbox và cấm tuyệt đối các thao tác can thiệp trực tiếp trên môi trường Production.

### 2.1 Service Roles và IAM Policies Detail

#### A. Role: `tf-2-cdo-03-orchestrator-role` (Lambda Orchestrator Service Role)

Role này chỉ được cấp các quyền đọc dữ liệu chi phí từ Athena/S3, gọi trực tiếp ECS Fargate thông qua tên miền AWS Cloud Map, và ghi log vào DynamoDB.

Dưới đây là IAM Policy chi tiết gắn kèm với Role này:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "AthenaQueryExecution",
            "Effect": "Allow",
            "Action": [
                "athena:StartQueryExecution",
                "athena:StopQueryExecution",
                "athena:GetQueryExecution",
                "athena:GetQueryResults",
                "athena:GetWorkGroup"
            ],
            "Resource": "arn:aws:athena:ap-southeast-1:*:workgroup/primary"
        },
        {
            "Sid": "GlueMetadataAccess",
            "Effect": "Allow",
            "Action": [
                "glue:GetDatabase",
                "glue:GetTable",
                "glue:GetPartitions"
            ],
            "Resource": [
                "arn:aws:glue:ap-southeast-1:*:catalog",
                "arn:aws:glue:ap-southeast-1:*:database/finops_db",
                "arn:aws:glue:ap-southeast-1:*:table/finops_db/cur"
            ]
        },
        {
            "Sid": "S3CURDataAccess",
            "Effect": "Allow",
            "Action": [
                "s3:GetObject",
                "s3:ListBucket",
                "s3:PutObject"
            ],
            "Resource": [
                "arn:aws:s3:::company-cdo-*-telemetry",
                "arn:aws:s3:::company-cdo-*-telemetry/*"
            ]
        },
        {
            "Sid": "DynamoDBAuditTrailWrite",
            "Effect": "Allow",
            "Action": [
                "dynamodb:PutItem",
                "dynamodb:GetItem"
            ],
            "Resource": "arn:aws:dynamodb:ap-southeast-1:*:table/finops-audit-trail"
        },
        {
            "Sid": "DynamoDBRollbackCacheWrite",
            "Effect": "Allow",
            "Action": [
                "dynamodb:PutItem",
                "dynamodb:GetItem"
            ],
            "Resource": "arn:aws:dynamodb:ap-southeast-1:*:table/finops-rollback-cache"
        },
        {
            "Sid": "CostExplorerAccess",
            "Effect": "Allow",
            "Action": [
                "ce:GetCostAndUsage"
            ],
            "Resource": "*"
        },
        {
            "Sid": "CloudWatchMetricsAccess",
            "Effect": "Allow",
            "Action": [
                "cloudwatch:GetMetricData"
            ],
            "Resource": "*"
        },
        {
            "Sid": "KMSDataEncryptionKeyAccess",
            "Effect": "Allow",
            "Action": [
                "kms:Decrypt",
                "kms:GenerateDataKey"
            ],
            "Resource": "arn:aws:kms:ap-southeast-1:*:key/tf-2-cdo-03-kms-key"
        }
    ]
}
```

#### B. Role: `tf-2-cdo-03-delete-resource-role` (Lambda Delete Resource Service Role)

Role này được gán cho Lambda xử lý hành động ngăn chặn (Approve/Rollback) kích hoạt từ Slack. Nó cần quyền Assume Role sang tài khoản Spoke để thực hiện dừng tài nguyên lãng phí.

IAM Policy chi tiết gắn kèm với Role này:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "AssumeDevAccountRole",
            "Effect": "Allow",
            "Action": "sts:AssumeRole",
            "Resource": "arn:aws:iam::*:role/containment-executor-role"
        },
        {
            "Sid": "DynamoDBAuditTrailUpdate",
            "Effect": "Allow",
            "Action": [
                "dynamodb:UpdateItem",
                "dynamodb:PutItem"
            ],
            "Resource": "arn:aws:dynamodb:ap-southeast-1:*:table/finops-audit-trail"
        },
        {
            "Sid": "DynamoDBRollbackCacheAccess",
            "Effect": "Allow",
            "Action": [
                "dynamodb:GetItem",
                "dynamodb:PutItem",
                "dynamodb:DeleteItem"
            ],
            "Resource": "arn:aws:dynamodb:ap-southeast-1:*:table/finops-rollback-cache"
        },
        {
            "Sid": "SecretsManagerGetSlackSecret",
            "Effect": "Allow",
            "Action": "secretsmanager:GetSecretValue",
            "Resource": "arn:aws:secretsmanager:ap-southeast-1:*:secret:slack-signature-signing-secret-*"
        }
    ]
}
```

#### C. Role: `tf-2-cdo-03-ai-engine-role` (ECS Fargate AI Engine Service Role)

Role này được gán cho các ECS Task chạy AI Engine trong Private Subnet của VPC. Nó cho phép AI Engine tải các mô hình cấu hình và gọi dịch vụ Amazon Bedrock để suy diễn AI.

IAM Policy chi tiết gắn kèm với Role này:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "BedrockInferenceAccess",
            "Effect": "Allow",
            "Action": [
                "bedrock:InvokeModel",
                "bedrock:InvokeModelWithResponseStream"
            ],
            "Resource": [
                "arn:aws:bedrock:ap-southeast-1::foundation-model/amazon.nova-pro-*"
            ]
        },
        {
            "Sid": "DynamoDBAccess",
            "Effect": "Allow",
            "Action": [
                "dynamodb:GetItem",
                "dynamodb:PutItem",
                "dynamodb:UpdateItem"
            ],
            "Resource": [
                "arn:aws:dynamodb:ap-southeast-1:*:table/finops-cdo-platform",
                "arn:aws:dynamodb:ap-southeast-1:*:table/finops-idempotency"
            ]
        },
        {
            "Sid": "S3TelemetryBucketAccess",
            "Effect": "Allow",
            "Action": [
                "s3:GetObject",
                "s3:ListBucket",
                "s3:PutObject"
            ],
            "Resource": [
                "arn:aws:s3:::company-cdo-*-telemetry",
                "arn:aws:s3:::company-cdo-*-telemetry/*"
            ]
        },
        {
            "Sid": "KMSKeyAccess",
            "Effect": "Allow",
            "Action": [
                "kms:Decrypt",
                "kms:GenerateDataKey"
            ],
            "Resource": "arn:aws:kms:ap-southeast-1:*:key/tf-2-cdo-03-kms-key"
        }
    ]
}
```

#### D. Ràng buộc an toàn cốt lõi (Boundary Enforcement Policy tại Spoke Account)

Để bảo vệ an toàn và ngăn chặn các hành động phá hoại, IAM Role `containment-executor-role` tại tài khoản Spoke cấu hình giới hạn cứng:

1. **Cấm tuyệt đối hành động Terminate/Delete tài nguyên:** Chỉ cho phép các hành động `StopInstances`, `StopDBInstance`, `StopNotebookInstance`. Không gán các quyền `TerminateInstances` hoặc `DeleteDBInstance`.
2. **Chỉ can thiệp trên môi trường Sandbox/Dev:** Thao tác stop bắt buộc đi kèm điều kiện kiểm tra Tag:

    ```json
    "Condition": {
        "StringEquals": {
            "aws:ResourceTag/environment": ["sandbox", "dev"]
        }
    }
    ```

---

## 3. Secrets Management (Quản lý thông tin bí mật)

Để tránh rò rỉ thông tin đăng nhập, token bảo mật và các khóa API nhạy cảm, toàn bộ bí mật được quản lý tập trung và tiêm (inject) động vào ứng dụng vào thời điểm runtime.

### 3.1 Secrets Inventory (Danh mục bí mật)

| Secret Name | Storage Service | Rotation Cadence | Accessed By | Justification |
|---|---|---|---|---|
| `/tf-2/cdo-03/slack/webhook` | AWS Systems Manager (SSM) Parameter Store (SecureString) | Thay đổi thủ công khi cần | Lambda Alert Processor | Webhook URL dùng để gửi cảnh báo Block Kit đến kênh Slack của đội Tài chính/Kỹ thuật. |
| `slack-signature-signing-secret` | AWS Secrets Manager | Thay đổi thủ công khi cần | Lambda Delete Resource | Dùng để xác thực yêu cầu gửi từ Slack (Slack Signature Verification) nhằm chống giả mạo nút Approve/Reject. |

### 3.2 Secrets Rotation and Retrieval Mechanism (Cơ chế xoay vòng và truy xuất thông tin mật)

* **Truy xuất Runtime (Runtime Retrieval):** Các container chạy trên ECS Fargate và các hàm Lambda không được lưu trữ cứng thông tin bí mật trong biến môi trường hoặc mã nguồn. Thay vào đó, chúng gọi trực tiếp đến AWS Secrets Manager hoặc Systems Manager Parameter Store tại thời điểm khởi chạy hoặc thực thi (Runtime).
* **Cơ chế lưu tạm (Caching):** Để giảm thiểu số lượng cuộc gọi API (giảm chi phí và tránh bị rate limit từ AWS API), các ứng dụng triển khai cơ chế Caching cục bộ cho các token bí mật với thời gian sống (TTL) là 5 phút. Sau 5 phút, ứng dụng sẽ thực hiện gọi lại Secrets Manager để lấy giá trị mới nhất.
* **Loại bỏ thông tin kết nối DB:** Do sử dụng DynamoDB (serverless) làm database duy nhất cho audit và cache, hệ thống loại bỏ hoàn toàn nhu cầu quản lý database credentials tĩnh, giảm thiểu rủi ro bảo mật rò rỉ thông tin đăng nhập.

---

## 4. Encryption (Mã hóa dữ liệu)

Chúng tôi triển khai mã hóa toàn diện dữ liệu cả khi lưu trữ (At rest) và khi truyền truyền trên mạng (In transit).

### 4.1 Encryption at Rest (Mã hóa dữ liệu lưu trữ)

Để đảm bảo tính độc lập và kiểm soát quyền truy cập chặt chẽ, chúng tôi sử dụng khóa KMS do khách hàng quản lý (Customer Managed Key - CMK) thay vì khóa mặc định của AWS (AWS Managed Key).

| Data Store | AWS Service | Encryption Method | KMS Key Used | SOC2 Compliance Note |
|---|---|---|---|---|
| **Audit Log Table** | Amazon DynamoDB | KMS Server-Side Encryption | `tf-2-cdo-03-kms-key` | Dữ liệu log hành động ngăn chặn được mã hóa trước khi ghi xuống đĩa cứng vật lý của AWS. |
| **Rollback Cache Table** | Amazon DynamoDB | KMS Server-Side Encryption | `tf-2-cdo-03-kms-key` | Dữ liệu rollback payload dạng `boto3_equivalent` phục vụ hoàn tác trực tiếp. |
| **Athena Query Results** | Amazon S3 | Server-Side Encryption (SSE-KMS) | `tf-2-cdo-03-kms-key` | Kết quả truy vấn tạm của Athena trên S3 được mã hóa tự động và tự xóa sau 7 ngày qua S3 Lifecycle Policy. |
| **Billing Reports** | Amazon S3 | SSE-KMS với Object Lock | `tf-2-cdo-03-kms-key` | Bật tính năng Object Lock ở chế độ Compliance trong 90 ngày để chống sửa đổi/xóa log CUR thô. |

### 4.2 Encryption in Transit (Mã hóa dữ liệu truyền tải)

* **HTTPS/TLS 1.2+ Only:** Toàn bộ các cuộc gọi API giữa các thành phần bắt buộc phải sử dụng giao thức HTTPS với phiên bản TLS tối thiểu là 1.2.
* **VPC Endpoint Private Path:** Dữ liệu CUR từ S3 truyền qua Athena và Lambda hoàn toàn đi qua đường truyền nội bộ riêng tư của AWS thông qua Gateway Endpoint, loại bỏ hoàn toàn việc truyền gói tin qua Internet công cộng.

---

## 5. Audit Logging (Nhật ký kiểm toán)

Nhật ký kiểm toán chi tiết giúp doanh nghiệp có khả năng truy vết nguồn gốc (non-repudiation) cho bất kỳ hành động can thiệp hạ tầng nào.

### 5.1 Cấu trúc bản ghi nhật ký kiểm toán (DynamoDB Schema)

Mỗi khi Lambda thực hiện hành động ngăn chặn (hoặc mô phỏng ở chế độ Dry-Run), một bản ghi chi tiết dạng JSON sẽ được đẩy vào bảng DynamoDB `finops-audit-trail`. Bản ghi này lưu vết chi tiết bao gồm thông tin về tác nhân (actor), trạng thái trước/sau của tài nguyên (before/after state) và payload rollback phục vụ hoàn tác:

```json
{
    "IdempotencyKey": "squad-data-science:202606:detect",
    "AuditID": "d3b07384-d113-4ec6-a5af-720c242e2739",
    "AnomalyID": "ANM-2026-0624A",
    "Timestamp": "2026-06-24T00:01:15Z",
    "Squad": "squad-data-science",
    "Service": "AmazonRDS",
    "ResourceID": "arn:aws:rds:ap-southeast-1:123456789012:db:db-sandbox-orphan-01",
    "CostSpike": 400.0,
    "Confidence": 0.92,
    "AnomalyType": "runaway_usage",
    "ActionTaken": "AUTO_STOPPED",
    "Actor": "arn:aws:iam::200000000012:role/tf-2-cdo-03-delete-resource-role",
    "BeforeState": {
        "Status": "available",
        "Tags": {
            "Environment": "sandbox",
            "Squad": "data-science"
        }
    },
    "AfterState": {
        "Status": "stopping",
        "Tags": {
            "Environment": "sandbox",
            "Squad": "data-science",
            "FinOpsAction": "Auto_Stopped"
        }
    },
    "RollbackPayload": {
        "boto3_command": "start_db_instance",
        "params": {
            "DBInstanceIdentifier": "db-sandbox-orphan-01"
        }
    },
    "RollbackStatus": "PENDING",
    "ttl_expiry": 1782336075
}
```

* **Thời gian lưu trữ (Retention period):** Toàn bộ các bản ghi kiểm toán được cấu hình TTL tự động dọn dẹp bằng trường `ttl_expiry` với thời gian tồn tại tối thiểu là **90 ngày** (Timestamp + 90 ngày) theo đúng yêu cầu tuân thủ SOC2.

### 5.2 Idempotency Check and Deduplication Flow (Cơ chế kiểm tra trùng lặp và đối soát)

Do hệ thống chạy batch định kỳ được kích hoạt bởi EventBridge, có rủi ro là một chu kỳ quét có thể bị kích hoạt trùng lặp do cơ chế retry hoặc lỗi từ hạ tầng AWS (At-least-once delivery). Để chống trùng lặp dữ liệu:

* **Tạo IdempotencyKey:** Lambda Orchestrator tạo ra một `IdempotencyKey` duy nhất cho mỗi lượt quét dựa trên định dạng: `{tenant_id}:{billing_period_date}:{step}` (ví dụ: `squad-data-science:202606:detect`), bắt buộc sử dụng các hậu tố đại diện tương ứng cho từng bước của pipeline (`:detect`, `:decide`, `:verify`) để tránh trùng lặp và xung đột cache.
* **Kiểm tra trùng lặp trên DynamoDB:** Trước khi bắt đầu thực hiện truy vấn Athena và gửi dữ liệu cho AI Engine, Orchestrator sẽ thử thực hiện ghi một bản ghi ghi nhận trạng thái khởi chạy (`STATUS=INITIALIZED`) vào bảng DynamoDB `finops-audit-trail`.
* **Sử dụng Conditional Write:** Lệnh ghi sử dụng điều kiện `attribute_not_exists(IdempotencyKey)`. Nếu bản ghi đã tồn tại (tức lượt quét cho chu kỳ này đã hoặc đang được xử lý), DynamoDB sẽ trả về lỗi `ConditionalCheckFailedException`. Orchestrator sẽ phát hiện lỗi này, ghi log cảnh báo trùng lặp và dừng thực thi một cách an toàn mà không phát sinh thêm chi phí phân tích AI hay gửi cảnh báo Slack thừa.

---

## 6. Container & ECS Fargate Security (An ninh Container)

Chúng tôi bảo đảm tính an toàn cho môi trường container chạy AI Engine trên ECS Fargate:

1. **Image Vulnerability Scanning (Quét lỗ hổng Image):** Tích hợp công cụ quét image tự động của AWS ECR (quét khi push image). Toàn bộ các lỗ hổng mức độ **CRITICAL** bắt buộc phải bằng 0 và lỗ hổng mức độ **HIGH** phải nhỏ hơn hoặc bằng 3 kèm tài liệu giải trình giảm thiểu rủi ro thì mới được phép deploy lên Fargate.
2. **Read-Only Root Filesystem (Hệ thống tệp chỉ đọc):** Cấu hình tác vụ Fargate chạy với phân vùng root ở chế độ chỉ đọc nhằm ngăn chặn mã độc ghi đè file hệ thống:

    ```json
    "readonlyRootFilesystem": true
    ```

3. **Chặn đặc quyền tối cao (Run As Non-Root):** Cấu hình Dockerfile của AI Engine chạy dưới quyền user không phải root (ví dụ: gán `USER appuser` trong Dockerfile) và tắt quyền hạn leo thang trong task definition.

---

## 7. Compliance Touchpoints (Bản đồ tuân thủ chuẩn SOC2 Type II)

Để hỗ trợ đắc lực cho CFO trong việc kiểm toán doanh nghiệp, chúng tôi ánh xạ các thành phần hạ tầng của dự án tới các kiểm soát (controls) của tiêu chuẩn bảo mật SOC2 Type II:

| Kiểm soát SOC2 | Yêu cầu kiểm soát | Giải pháp đáp ứng của FinOps Watch |
|---|---|---|
| **CC6.1 (Logical Access)** | Hạn chế quyền truy cập logic vào hệ thống, dữ liệu chỉ gán cho người có thẩm quyền. | *Áp dụng IAM Least Privilege cho Lambda.<br>* Bắt buộc xác thực chữ ký (Slack Signature Verification) trước khi thực hiện Approve hành động ngăn chặn qua Slack. |
| **CC6.3 (Data Transmission)** | Bảo vệ dữ liệu truyền tải chống nghe lén và sửa đổi. | *100% dữ liệu truyền qua HTTPS/TLS 1.2+.<br>* Sử dụng VPC Gateway Endpoint để truyền file CUR nội bộ, không qua Internet. |
| **CC7.2 (System Monitoring)** | Giám sát hạ tầng để phát hiện các hành vi bất thường hoặc lỗ hổng. | *Tích hợp AI Engine phân tích dữ liệu CUR liên tục.<br>* Cấu hình CloudWatch Alarm giám sát lỗi của Lambda Orchestrator. |
| **CC8.1 (Change Management)** | Quản lý thay đổi hạ tầng có phê duyệt và kiểm tra vết. | *Toàn bộ hạ tầng VPC, Lambda, DynamoDB được định nghĩa 100% bằng Terraform (IaC).<br>* Mọi thay đổi phải đi qua Pull Request trên GitHub, chạy CI tự động và lưu lịch sử Git. |

---

## 8. Threat Modeling & Risk Registry (Mô hình hóa mối đe dọa và quản lý rủi ro)

Để đảm bảo hệ thống FinOps Watch có khả năng chống chịu trước các cuộc tấn công mạng phổ biến và bảo vệ tuyệt đối hạ tầng multi-account của doanh nghiệp, chúng tôi thực hiện mô hình hóa mối đe dọa theo tiêu chuẩn STRIDE và đề xuất các biện pháp giảm thiểu tương ứng:

| Loại mối đe dọa (STRIDE) | Mô tả chi tiết mối đe dọa | Tác động đến hệ thống | Biện pháp giảm thiểu kiến trúc (Mitigation) |
|---|---|---|---|
| **Spoofing (Giả mạo)** | Kẻ tấn công giả mạo Slack Server gửi callback HTTP POST giả đến Delete Resource Lambda URL nhằm tắt các tài nguyên quan trọng trên AWS. | Ngừng hoạt động các tài nguyên sản xuất (mặc dù có chốt chặn môi trường), gây gián đoạn dịch vụ nghiêm trọng. | Thực hiện **Slack Signature Verification** bắt buộc bằng cách băm SHA256 payload với Slack Signing Secret lấy từ Secrets Manager. Mọi request không khớp chữ ký đều bị từ chối với mã lỗi 401. |
| **Tampering (Sửa đổi dữ liệu)** | Kẻ tấn công sửa đổi kết quả phân tích bất thường trên đường truyền từ ECS Fargate đến API Gateway hoặc thay đổi log hóa đơn CUR trên S3. | Làm sai lệch báo cáo tài chính của CFO, bỏ lọt các sự cố rò rỉ chi phí lớn hoặc kích hoạt ngăn chặn sai. | *Mã hóa TLS 1.2+ toàn bộ luồng truyền dữ liệu.<br>* Sử dụng VPC Gateway Endpoint để cô lập hoàn toàn traffic S3.<br>* Bật **S3 Object Lock** ở chế độ Compliance trong 90 ngày để chống sửa đổi/xóa tệp tin CUR thô. |
| **Repudiation (Chối bỏ)** | Một kỹ sư thực hiện hành động ngăn chặn hoặc hoàn tác tài nguyên qua Slack nhưng chối bỏ trách nhiệm, hệ thống không lưu vết người thực thi. | Khó khăn khi kiểm toán bảo mật SOC2, không xác định được trách nhiệm khi có sự cố hạ tầng xảy ra. | Hệ thống bắt buộc ghi nhật ký kiểm toán (Audit Trail) vào DynamoDB ghi rõ trường `Actor` (IAM Role/Slack User ID), mã hóa KMS và lưu trữ vĩnh viễn (hoặc TTL 90 ngày) không thể xóa sửa bởi người dùng thông thường. |
| **Information Disclosure (Lộ thông tin)** | Dữ liệu chi phí nhạy cảm của doanh nghiệp bị rò rỉ ra internet thông qua log CloudWatch hoặc các tệp kết quả Athena lưu trên S3. | Lộ lọt thông tin tài chính mật của doanh nghiệp, vi phạm chính sách bảo mật thông tin nội bộ. | *Mã hóa toàn bộ S3 Bucket và DynamoDB Audit Trail bằng Customer Managed Key (CMK) với chính sách IAM nghiêm ngặt.<br>* Cấu hình S3 Lifecycle Policy tự động dọn dẹp các tệp kết quả Athena tạm thời sau 7 ngày. |
| **Elevation of Privilege (Leo thang đặc quyền)** | Kẻ tấn công lợi dụng Lambda Delete Resource để assume role có quyền quản trị cao nhằm tạo mới hoặc xóa tài nguyên ngoài phạm vi FinOps. | Chiếm đoạt tài khoản AWS, tạo tài nguyên đào tiền ảo hoặc xóa toàn bộ database. | Áp dụng chính sách **IAM Permission Boundary** trên IAM Role của Dev Account. Chỉ cho phép các API `Stop` tài nguyên, cấm tuyệt đối các hành vi `Delete` hay `Terminate` và chỉ giới hạn trên các tài nguyên có tag `Environment=sandbox`. |

---

## 9. Related documents (Tài liệu liên quan)

* [02_infra_design.md](02_infra_design.md) - Sơ đồ mạng vật lý và phân bổ tài nguyên.
* [08_adrs.md](08_adrs.md) - Các quyết định kiến trúc quan trọng làm cơ sở cho thiết kế bảo mật này (chọn DynamoDB và Slack ChatOps).
