# Infrastructure Design - Task Force 2 - CDO cdo-03

Tài liệu này đặc tả chi tiết kiến trúc hạ tầng (Infrastructure Design) của hệ thống FinOps Watch do nhóm CDO cdo-03 triển khai. Hệ thống tuân thủ mô hình Serverless-First kết hợp với thiết kế VPC hoàn toàn riêng tư không sử dụng NAT Gateway (NAT-less VPC) và cơ chế co giãn Fargate theo lịch (Scheduled Auto-Scaling) nhằm tối ưu hóa chi phí vận hành cố định xuống mức tối thiểu mà vẫn đảm bảo tính sẵn sàng cao và an toàn bảo mật.

---

## 1. Architecture diagram

![So do kien truc FinOps Watch CDO cdo-03](assets/Architect_V3_page-0001.jpg)

*Caption: Sơ đồ kiến trúc hệ thống FinOps Watch CDO cdo-03 được triển khai trên vùng Singapore (ap-southeast-1). Hệ thống được cô lập hoàn toàn trong mạng Private Subnets và giao tiếp với các dịch vụ AWS managed thông qua VPC Endpoints nội bộ, loại bỏ hoàn toàn NAT Gateway để tối ưu hóa chi phí.*

### Các luồng hoạt động chính trong hệ thống (Main Operational Flows)

1. **Luồng 1: Định kỳ quét chi phí và gọi AI Engine (Scheduled Batch Analysis Flow):**
    - Amazon EventBridge kích hoạt Lambda Orchestrator (finops-batch-trigger) chạy định kỳ vào lúc 02:00 UTC hàng ngày.
    - Đồng thời, Application Auto Scaling thực hiện nâng số lượng task của ECS Service ai-engine trong Private Subnets từ 0 lên 1 task vào lúc 01:55 UTC (5 phút trước giờ chạy batch) để chuẩn bị tài nguyên tính toán.
    - Lambda Orchestrator thực hiện truy vấn dữ liệu hóa đơn CUR nén dạng .json.gz từ S3 bucket (company-cdo-{account_id}-telemetry) thông qua dịch vụ Athena (Glue Catalog). Đồng thời, nó lấy thông tin hiệu năng traffic_volume 24 giờ qua từ CloudWatch.
    - **Cơ chế dự phòng khi CUR trễ (>36h):** Lambda Orchestrator tự động gọi API Cost Explorer lấy dữ liệu dự phòng, xác định các dịch vụ bị thiếu (missing_resources) và đặt cờ telemetry_delay_event = true để báo cho AI Engine.
    - Lambda Orchestrator gửi HTTP POST đồng bộ chứa payload với con trỏ S3_POINTER (chỉ gửi đường dẫn S3 thay vì nhúng toàn bộ dữ liệu thô để tránh quá tải dung lượng và timeout) trực tiếp tới AI Engine trên ECS Fargate (định tuyến nội bộ qua tên miền AWS Cloud Map: ai-engine.cdo-03.tf-2.internal:8080) tại endpoint /v1/detect (yêu cầu SLO p99 < 300ms).
    - Sau khi hoàn thành lượt chạy batch, Application Auto Scaling tự động hạ số lượng task của ECS Service ai-engine về 0 task vào lúc 03:20 UTC để tránh lãng phí chi phí chạy rỗng.
2. **Luồng 2: Phản hồi bất thường và gửi cảnh báo bất đồng bộ (Asynchronous Anomaly & Alerting Flow):**
    - Kết quả phân tích bất thường được AI Engine trả về dưới dạng HTTP response đồng bộ cho Lambda Orchestrator (finops-batch-trigger).
    - Lambda Orchestrator sau đó ghi nhận thông tin và gửi trực tiếp tin nhắn cảnh báo vào hàng đợi SQS Queue (finops-watch-audit).
    - Hàng đợi SQS Queue tự động kích hoạt Lambda Alert Processor (finops-alert-processor) chạy ngoài VPC (Non-VPC).
    - Lambda Alert Processor gửi thông báo cảnh báo trực quan dạng Block Kit tới các kênh Slack tương ứng (#finops-alert-finance và #finops-alert-engineer).
3. **Luồng 3: Phê duyệt can thiệp và hoàn tác tài nguyên từ Slack (Slack ChatOps & Remediation Flow):**
    - Kỹ sư xem cảnh báo trên Slack và tương tác trực tiếp qua các nút bấm (Approve / Rollback).
    - Slack Server gửi HTTP POST callback tới API Gateway Public trỏ về Lambda Orchestrator (hoặc alert-processor).
    - Nếu hành động là **Approve (Containment)**: Lambda thực hiện Assume Role sang Spoke Account (môi trường Sandbox/Dev) thông qua IAM Role containment-executor-role, truyền Session Tag tenant_id phục vụ kiểm toán ABAC, thực hiện Stop tài nguyên lãng phí bằng API AWS SDK (boto3).
    - Nếu hành động là **Rollback**: Lambda truy xuất trực tiếp lệnh hoàn tác (boto3_equivalent) lưu trữ tại bảng DynamoDB finops-cdo-platform (được ghi lại bởi Orchestrator ngay khi nhận kết quả từ AI Engine), tự thực thi lệnh qua boto3 để khởi động lại tài nguyên. Tiếp theo, Lambda containment-executor-role thông báo vào SQS finops-watch-rollback.

---

## 2. Component table

Hệ thống được cấu thành bởi các dịch vụ AWS tối ưu hóa theo mô hình Serverless và Private Networking:

| Component | AWS Service | Reason | Cost note (50 Tenants) |
|---|---|---|---|
| Compute (AI Engine) | AWS ECS Fargate | Chạy Docker container host AI Engine trong mạng private. Áp dụng Scheduled Auto-Scaling chỉ chạy 1.5 giờ/ngày. | $0.055 / tenant / tháng (Chi phí thực tế chạy batch) |
| Compute (Orchestration) | AWS Lambda | Dùng cho Batch Orchestration và Alert Processing. Chạy dạng pay-per-use, tối ưu hóa chi phí chạy rỗng bằng $0. | $0.00 / tenant / tháng (Nằm trong Free Tier) |
| API entry | Amazon API Gateway (Public) & Internal ALB | API Gateway Public nhận callback phản hồi từ Slack và chuyển tới Lambda Orchestrator. Internal ALB định tuyến traffic nội bộ từ Lambda Orchestrator vào các ECS Task. | $0.20 / tenant / tháng (Chi phí ALB phân bổ) |
| Database | Amazon DynamoDB | Lưu trữ Audit Trail, bộ đệm hoàn tác rollback-cache, idempotency-cache và feature-store. Thiết lập chế độ On-demand và mã hóa KMS. | $0.001 / tenant / tháng (Pay-per-request) |
| Storage | Amazon S3 | Lưu trữ dữ liệu hóa đơn thô (S3 bucket company-cdo-{account_id}-telemetry) phục vụ Athena và lưu trữ rollback-cache dự phòng. | $0.007 / tenant / tháng |
| Event bus | Amazon EventBridge & Amazon SQS | EventBridge kích hoạt cron schedule chạy batch. SQS quản lý hàng đợi audit và rollback bất đồng bộ. | $0.00 / tenant / tháng |
| Private Networking | AWS PrivateLink (VPC Endpoints) | Thiết lập 8 Interface Endpoints (sts, ec2, logs, athena, bedrock-runtime, sqs, ecr.api, ecr.dkr) và 2 Gateway Endpoints. | $2.304 / tenant / tháng (Chi phí cố định phân bổ) |
| Observability | Amazon QuickSight & Amazon CloudWatch | QuickSight hiển thị chi phí trực quan cho CFO. CloudWatch thu thập logs và metrics của container/Lambda. | $0.40 / tenant / tháng |

---

## 3. Differentiation angle deep-dive

### 3.1 Why this angle?

Lựa chọn mô hình **Zero-NAT kết hợp 100% Private VPC và ECS Fargate Scheduled Scaling** giải quyết triệt để hai bài toán khó nhất của dự án: bảo mật tuyệt đối dữ liệu tài chính của doanh nghiệp và tối ưu chi phí vận hành hệ thống FinOps.

- **NAT-less VPC:** Loại bỏ NAT Gateway tiết kiệm cố định 32.85 USD/tháng cho mỗi NAT Gateway và loại bỏ hoàn toàn phí truyền dữ liệu 0.045 USD/GB qua NAT.
- **Non-VPC Lambdas:** Đưa các Lambda tương tác bên ngoài (Slack Webhook/Callback) ra ngoài VPC giúp chúng gọi internet miễn phí, trong khi các tài nguyên nhạy cảm bên trong VPC vẫn được cô lập hoàn toàn.
- **Fargate Scheduled Scaling:** Khắc phục nhược điểm giới hạn timeout 15 phút của Lambda (gặp khó khăn khi phân tích file CUR thô lớn lên tới 500MB) bằng cách sử dụng ECS Fargate, nhưng loại bỏ chi phí chạy rỗng Fargate bằng cách chỉ chạy 1.5 giờ/ngày vào khung giờ batch.

### 3.2 Vượt trội ở đâu (số liệu so sánh với CDO-06)

- **Chi phí Fargate compute:** CDO-06 dùng Lambda Container để chạy AI Engine nhằm tránh chi phí chạy rỗng, nhưng đối mặt với rủi ro timeout 15 phút. cdo-03 dùng ECS Fargate kết hợp Scheduled Auto-Scaling chỉ tốn 2.77 USD/tháng cho toàn bộ hệ thống (~0.055 USD/tenant/tháng), giải quyết triệt để rủi ro timeout mà chi phí vẫn tương đương.
- **Chi phí cố định VPC Endpoints:** CDO-06 duy trì Secrets Manager VPC Endpoint trong mạng VPC riêng. cdo-03 loại bỏ Secrets Manager VPC Endpoint bằng cách sử dụng IAM Roles kết nối trực tiếp DynamoDB và S3 nội bộ, giúp tiết kiệm thêm 14.40 USD/tháng chi phí VPC Endpoint.
- **Chi phí điều phối và dashboard:** CDO-06 dùng Step Functions (tốn phí chuyển đổi trạng thái) và Custom Frontend tự host trên S3/CloudFront/Cognito. cdo-03 sử dụng Lambda Orchestrator đơn giản và Amazon QuickSight serverless, giúp giảm Ops overhead từ 6 giờ/tuần xuống chỉ còn 1 giờ/tuần.

### 3.3 Weakness chấp nhận

- Độ trễ khởi động nguội (cold start) của Lambda khi gọi Athena. Vì hệ thống chạy batch định kỳ chạy ngầm nên độ trễ vài giây hoàn toàn chấp nhận được.
- ECS Fargate sẽ ở trạng thái offline ngoài khung giờ chạy batch (01:55-03:20 UTC). Do đó, các yêu cầu phân tích ad-hoc ngoài khung giờ này sẽ không được xử lý ngay lập tức mà phải đợi đến chu kỳ tiếp theo hoặc được điều phối bật task thủ công. Hạn chế này được chấp nhận vì tính chất của hệ thống FinOps là phân tích định kỳ 24 giờ.

---

## 4. Multi-tenant approach

### 4.1 Tenant model

- **Tenant ID format:** UUID v4 đại diện cho từng AWS linked account hoặc squad phát triển.
- **Header:** X-Tenant-Id bắt buộc phải có trong mọi cuộc gọi API để phân luồng dữ liệu.
- **Subscription tiers:** basic (quét 48h) / pro (quét 24h) / enterprise (quét 12h và có Provisioned Concurrency cho Lambda).

### 4.2 Isolation pattern

- **Data isolation:** Chọn mô hình Pool (Shared database với Row-Level Security) cho DynamoDB Audit Trail để tối ưu chi phí lưu trữ, phân tách bản ghi dựa trên trường tenant_id. Dữ liệu CUR trên S3 được phân tách theo thư mục (Prefix isolation) per-tenant.
- **Compute isolation:** Chọn mô hình Shared Compute Container trên ECS Fargate. Các task xử lý đa nhân thuê (multi-tenant) tuần tự dựa trên tenant_id truyền vào request.

### 4.3 Tenant onboarding flow (Bản thiết kế)

Quy trình tự động onboarding một Squad mới dưới 30 phút mà không cần can thiệp thủ công:

1. API Gateway tiếp nhận yêu cầu: `POST /tenants` (squad_name, email_lead).
2. AWS Step Functions kích hoạt luồng IaC tự động:
    - Tạo phân vùng lưu trữ CUR riêng biệt trên S3.
    - Khởi tạo IAM Role và Permission Boundary riêng cho Squad mới.
    - Ghi nhận cấu hình Squad vào bảng DynamoDB cdo_platform.
3. Hệ thống chạy tự động Smoke Test kiểm tra quyền truy cập S3/Athena.
4. Gửi thông báo thành công và thông tin cấu hình qua Slack Webhook của Squad Lead (thời gian thực hiện dưới 5 phút).

### 4.4 Noisy neighbor mitigation

- **Per-tenant quota:** Giới hạn tối đa 100 requests/phút đối với mỗi tenant tại lớp API Gateway.
- **Rate limiting:** Sử dụng API Gateway Usage Plans và API Keys riêng biệt cho từng tenant để kiểm soát lưu lượng.

---

## 5. Alternatives considered

### 5.1 Compute layer

- **Option A (Lambda + API GW):** Chi phí rẻ nhưng giới hạn 15 phút chạy không phù hợp cho AI Engine phân tích CUR lịch sử lớn.

- **Chosen (ECS Fargate + Scheduled Scaling):** Không giới hạn thời gian chạy, phù hợp đóng gói AI. Loại bỏ chi phí chạy rỗng bằng cách chỉ chạy 1.5 giờ/ngày.

### 5.2 Database

- **Option A (RDS PostgreSQL):** Truy vấn SQL mạnh nhưng chi phí duy trì cao (tối thiểu ~15 USD/tháng), không tối ưu ngân sách.

- **Chosen (Amazon DynamoDB):** Thiết kế serverless hoàn toàn, ghi log tốc độ cao với chi phí bằng 0 ở quy mô nhỏ, tự động dọn dẹp qua TTL sau 90 ngày.

---

## 6. Scaling strategy

- **Vertical:** Cấu hình cố định 1 vCPU và 2 GB RAM (ECS Task definition).
- **Horizontal (Auto-scaling):** ECS Auto Scaling tự động tăng số lượng task dựa trên CPU Utilization >= 70%. Giới hạn Min = 0 (ngoài giờ batch), Max = 3 tasks để bảo vệ ngân sách.

---

## 7. Failure modes + recovery

| Failure | Detection | Recovery | RTO | RPO |
|---|---|---|---|---|
| Task ECS bị sập | ECS Container Health check | ECS tự động phát hiện và khởi động lại task mới thay thế. | < 60s | 0 |
| Sự cố AZ | CloudWatch Alarm / Route53 Health check | Cloud Map DNS tự động cập nhật và loại bỏ IP của AZ gặp sự cố, định tuyến traffic sang AZ còn lại. | < 10s | 0 |
| Sập SQS / Cloud Map | CloudWatch Alarm | Orchestrator chuyển sang cơ chế ghi đè log lỗi cục bộ và thực hiện retry (Exponential Backoff). | < 5min | < 1min |

---

## 8. Safe Containment & Dry-Run Mode

### 8.1 Ba nguyên tắc giới hạn cứng (3 Boundary Constraints)

1. **NEVER terminate prod:** Tuyệt đối không tự động tắt, xóa hoặc thay đổi bất kỳ tài nguyên nào thuộc môi trường Production.
2. **NEVER delete data:** Tuyệt đối không xóa bất kỳ cơ sở dữ liệu (RDS/DynamoDB) hay file dữ liệu S3 của khách hàng.
3. **NEVER modify IAM:** Tuyệt đối không tự động sửa đổi hoặc cập nhật phân quyền IAM hoặc Security Group ở runtime.

### 8.2 Các kịch bản ngăn chặn (Containment Patterns)

- **EC2 Auto-Stop (Implemented):** Tự động gọi API dừng (Stop) các EC2 Instance được xác định là lãng phí trên môi trường Sandbox/Dev sau khi hết giờ làm việc.

- **RDS Auto-Stop (Designed):** Dừng (Stop) tạm thời các cơ sở dữ liệu RDS MySQL/PostgreSQL không phát sinh kết nối trên môi trường Sandbox/Dev để cắt giảm chi phí.
- **Alert-only & Resource Tagging (Designed):** Gắn nhãn FinOpsAction = Tagged_For_Review lên tài nguyên có cảnh báo bất thường để CFO và kỹ sư dễ dàng nhận diện, không can thiệp tắt máy đối với các tài nguyên nhạy cảm.

### 8.3 Chế độ chạy mô phỏng (Dry-Run Mode)

- **Kích hoạt:** Toàn bộ các kịch bản ngăn chặn trên đều hỗ trợ tham số `dry_run = true`. Khi Lambda Orchestrator bị khóa (is_locked = True) hoặc phát hiện tài nguyên thuộc môi trường Production, hệ thống tự động ép buộc chuyển sang Dry-Run Mode.

- **Logic vận hành:** Lambda Delete Resource bỏ qua việc gọi API AWS để dừng tài nguyên thực tế. Nó ghi nhận trạng thái mô phỏng thành công (`DRY_RUN_SUCCESS`) vào bảng DynamoDB Audit Trail, tạo cấu trúc rollback giả định, và gửi tin nhắn cảnh báo Slack dưới dạng: `[DRY-RUN] Phát hiện tài nguyên lãng phí. Hành động mô phỏng: Tắt RDS Instance database-dev-01.`
