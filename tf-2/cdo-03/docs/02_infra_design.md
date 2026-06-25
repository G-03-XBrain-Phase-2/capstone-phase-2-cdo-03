# Infrastructure Design - Task Force 2 · CDO cdo-03

Tài liệu này đặc tả chi tiết thiết kế hạ tầng (Infrastructure Architecture) của hệ thống FinOps Watch do nhóm CDO cdo-03 triển khai. Hệ thống được xây dựng theo kiến trúc Serverless-First kết hợp Zero-NAT và Bất đồng bộ hóa qua hàng đợi tin nhắn nhằm tối ưu hóa chi phí vận hành và tăng cường bảo mật.

---

## 1. Architecture diagram

![Sơ đồ kiến trúc FinOps Watch CDO cdo-03](../public/Architect_2_page-0001.jpg)

*Caption: Sơ đồ kiến trúc hệ thống FinOps Watch CDO cdo-03 được triển khai Multi-AZ, tối ưu hóa chi phí với thiết kế Zero-NAT và liên kết bất đồng bộ qua hàng đợi SQS.*

### Các luồng hoạt động chính trong hệ thống (Main Operational Flows)

1. **Luồng 1: Định kỳ quét chi phí và gọi AI Engine (Scheduled Batch Analysis Flow):**
   - Amazon EventBridge định kỳ kích hoạt Lambda Orchestrator (nằm trong VPC).
   - Lambda Orchestrator thực hiện truy vấn dữ liệu chi tiêu thô (CUR) từ S3 Bucket `company-cdo-200000000012-telemetry` thông qua Amazon Athena và Amazon S3 (giao tiếp nội bộ an toàn bằng cách đi qua VPC Endpoints). Đồng thời, Orchestrator truy vấn CloudWatch Metric Data (RequestCount từ ALB/CloudFront) để lấy dữ liệu `traffic_volume` của 24 giờ qua phục vụ lập dữ liệu `business_context` bắt buộc.
   - **Cơ chế Fallback khi CUR bị trễ (>36h):** Nếu dữ liệu CUR chưa sẵn sàng, Orchestrator tự động gọi API Cost Explorer (daily CE API) để lấy dữ liệu 30 ngày gần nhất làm phương án dự phòng, xác định các tài nguyên thiếu (`missing_resources`) và khoảng chênh lệch chi phí (`current_ce_cost_gap_usd`), đồng thời bật cờ `telemetry_delay_event = true` trong payload.
   - Sau khi tổng hợp xong dữ liệu đầu vào (gồm CUR, hiệu năng CloudWatch và ngữ cảnh doanh nghiệp), Lambda Orchestrator gửi yêu cầu phân tích `POST /v1/detect` qua HTTP POST tới Internal Application Load Balancer (ALB).
   - Internal ALB thực hiện cân bằng tải và định tuyến cuộc gọi đến các container của AI Engine chạy trên ECS Fargate nằm trong các Private Subnets của hai Availability Zones (`ap-southeast-1a` và `ap-southeast-1b`).
2. **Luồng 2: Phản hồi bất thường và gửi cảnh báo bất đồng bộ (Asynchronous Anomaly & Alerting Flow):**
   - Sau khi AI Engine trên ECS Fargate phân tích xong dữ liệu, nếu phát hiện bất thường, nó sẽ gửi kết quả bằng HTTP POST đến API Gateway Private (thông qua VPC Endpoint execute-api nội bộ).
   - API Gateway sử dụng cơ chế tích hợp trực tiếp (AWS Service Integration) để đẩy thẳng kết quả phân tích vào hàng đợi tin nhắn SQS Queue.
   - Khi có tin nhắn mới trong SQS, nó tự động kích hoạt Lambda Alert Processor (nằm ngoài VPC).
   - Lambda Alert Processor ghi nhận nhật ký kiểm toán (Audit Trail) vào bảng DynamoDB (qua VPC Endpoint) và đồng thời gửi thông báo cảnh báo đẹp mắt dạng Block Kit tới các kênh Slack tương ứng (`#finops-alert-finance` và `#finops-alert-engineer`).
3. **Luồng 3: Phê duyệt can thiệp và hoàn tác tài nguyên từ Slack (Slack ChatOps & Remediation Flow):**
   - Kỹ sư hoặc Quản lý xem thông tin alert trên Slack và nhấn các nút bấm tương tác (Approve / Rollback).
   - Slack Server gửi callback HTTP POST tới Lambda Function URL (Public Endpoint) của Lambda Delete Resource (nằm ngoài VPC).
   - Lambda Delete Resource tiến hành xác thực chữ ký của Slack (Slack Signature Verification).
   - Nếu chữ ký hợp lệ và hành động là **Approve (Containment)**: Lambda thực thi dừng (Stop) tài nguyên bằng lệnh tương ứng từ `applied_payload` trong kế hoạch hành động. Sau đó gửi `POST /v1/verify` để AI xác minh hiệu quả.
   - Nếu hành động là **Rollback**: Lambda truy xuất trực tiếp lệnh hoàn tác (`boto3_equivalent`) được lưu trữ tại bảng DynamoDB `finops-rollback-cache` (được ghi lại bởi Orchestrator ngay khi nhận kết quả `DecideResponse` từ AI Engine), thực thi lệnh trực tiếp qua thư viện AWS API (`boto3`) để khởi động (Start) lại tài nguyên, sau đó gọi `POST /v1/audit/{audit_id}/rollback` đồng thời đẩy thông báo vào SQS `finops-watch-rollback` để cập nhật trạng thái audit và đóng vòng lặp kiểm tra của AI Engine.
   - Kết quả thực thi được ghi nhận và cập nhật vào bảng DynamoDB `finops-audit-trail` để lưu vết kiểm toán phục vụ chuẩn SOC2.

---

## 2. Component table

| Component | AWS Service | Reason | Cost note |
|---|---|---|---|
| Compute | AWS Lambda & Amazon ECS Fargate | Lambda dùng cho Batch Orchestration và Alert Processing để tối ưu hóa chi phí chạy rỗng (pay-per-use). ECS Fargate host AI Engine nhằm cô lập hoàn toàn môi trường phân tích dữ liệu, tự động co giãn. | $0.169 / tenant / tháng |
| API entry | Amazon API Gateway (Private) & Internal ALB | API Gateway làm cổng tiếp nhận kết quả phân tích từ ECS đẩy vào SQS. Internal ALB chịu trách nhiệm cân bằng tải và định tuyến traffic từ Lambda Orchestrator vào các ECS Task ở 2 AZs. | $0.374 / tenant / tháng |
| Database | Amazon DynamoDB | Lưu trữ Audit Trail (bảng `finops-audit-trail`), bộ đệm hoàn tác (`finops-rollback-cache`), bảng bộ nhớ đệm chống trùng lặp (`finops-idempotency-{env}`) và kho lưu trữ đặc trưng (`finops-feature-store-{env}`). Hỗ trợ mã hóa KMS, phân tách dữ liệu và tự động dọn dẹp log cũ bằng cơ chế TTL. | $0.002 / tenant / tháng |
| Storage | Amazon S3 | Lưu trữ dữ liệu hóa đơn thô (S3 bucket `company-cdo-200000000012-telemetry`) phục vụ Athena, lưu trữ rollback-cache dự phòng và artifact model cho AI Engine. | $0.001 / tenant / tháng |
| Event bus | Amazon EventBridge & Amazon SQS | EventBridge kích hoạt cron schedule chạy batch. SQS gồm hàng đợi `finops-anomaly-queue` (nhận alert), `finops-watch-audit` (báo cáo log audit sang AI) và `finops-watch-rollback` (báo cáo hoàn tất rollback). | $0.001 / tenant / tháng |
| Observability | Amazon QuickSight & Amazon CloudWatch | QuickSight hiển thị chi phí trực quan cho CFO và các phòng ban mà không cần tự vận hành hạ tầng Dashboard. CloudWatch thu thập logs và metrics của container/Lambda. | $0.60 / tenant / tháng |

---

## 3. Differentiation angle deep-dive

### 3.1 Why this angle?

Nhóm CDO cdo-03 lựa chọn hướng đi **Serverless-First kết hợp Zero-NAT và Bất đồng bộ hóa (Asynchronous Decoupling)**. Lý do chính là tối ưu hóa tối đa chi phí vận hành cố định cho doanh nghiệp trong khi vẫn duy trì chuẩn bảo mật SOC2. 

Việc loại bỏ hoàn toàn NAT Gateway ra khỏi VPC giúp cdo-03 tiết kiệm được ~$32/tháng chi phí duy trì cố định và $0.045/GB phí xử lý dữ liệu. Để kết nối với bên ngoài (Slack), chúng tôi đưa các Lambda gửi cảnh báo và xử lý thao tác (Delete Resource) ra ngoài VPC (Non-VPC) để sử dụng hạ tầng internet công cộng miễn phí của AWS. Đối với lưu lượng nội bộ bên trong VPC, chúng tôi kết nối hoàn toàn thông qua VPC Endpoints an toàn.

### 3.2 Vượt trội ở đâu (số liệu)

| Axis | My number | Competing angle estimate (K8s-heavy / Always-on ECS) |
|---|---|---|
| Cost / tenant / month | $2.18 | $4.91 (EKS) / $2.50 (Always-on ECS) |
| P99 latency | < 2000ms | < 800ms |
| Ops overhead (hr/week) | 1 giờ/tuần | 5 - 8 giờ/tuần |
| Time to onboard tenant | < 5 phút | 15 - 30 phút |

### 3.3 Weakness chấp nhận

*   Độ trễ khởi động nguội (cold start) của Lambda khi gọi Athena và gửi dữ liệu ban đầu dao động khoảng 1-3 giây. Do hệ thống chạy batch định kỳ chạy ngầm nên điểm yếu này hoàn toàn chấp nhận được.
*   Thiết lập VPC Endpoints cho nhiều dịch vụ làm tăng độ phức tạp khi cấu hình Terraform ban đầu, nhưng bù lại mang lại sự an tâm tuyệt đối về an ninh mạng và tối ưu chi phí lâu dài.

---

## 4. Multi-tenant approach

### 4.1 Tenant model

- **Tenant ID format**: UUID v4 đại diện cho từng Squad/Account độc lập.
- **Header**: `X-Tenant-Id` bắt buộc phải có trong mọi cuộc gọi API để phân luồng dữ liệu.
- **Subscription tiers**: basic / pro / enterprise (ảnh hưởng trực tiếp đến tần suất quét dữ liệu và giới hạn quota cuộc gọi Bedrock).

### 4.2 Isolation pattern

- **Data isolation**: Chọn mô hình **Pool (Shared database with row-level security)** cho DynamoDB Audit Trail để tối ưu hóa chi phí lưu trữ, phân tách bản ghi dựa trên trường `tenant_id`. Dữ liệu CUR trên S3 được tổ chức theo cấu trúc thư mục phân tách (Prefix isolation) per-tenant.
- **Compute isolation**: Chọn mô hình **Shared Compute Container** trên ECS Fargate. Các task xử lý đa nhân thuê (multi-tenant) tuần tự dựa trên `tenant_id` truyền vào request.
- **Why this pattern**: Đảm bảo chi phí cực thấp cho mỗi tenant ($2.18/tháng) trong khi vẫn đảm bảo phân tách logic dữ liệu an toàn.

### 4.3 Tenant onboarding flow

```
1. POST /platform/v1/tenants (squad_name, email, tier)
2. AWS Step Functions kích hoạt luồng IaC tự động
3. Provision: Khởi tạo phân vùng S3, phân quyền IAM Role, đăng ký record cấu hình vào DynamoDB
4. Smoke test tự động kiểm tra quyền truy cập
5. Webhook gửi thông báo thành công về Slack của Squad Lead (< 5 phút)
```

### 4.4 Noisy neighbor mitigation

- **Per-tenant quota**: Giới hạn tối đa 100 req/phút đối với mỗi tenant tại lớp API Gateway.
- **Rate limiting**: Sử dụng API Gateway Usage Plans và API Keys riêng biệt cho từng tenant để kiểm soát lưu lượng.
- **Resource reservation**: Đối với Enterprise tier, hệ thống hỗ trợ định cấu hình Provisioned Concurrency trên Lambda để loại bỏ cold start.

---

## 5. Alternatives considered

### 5.1 Compute layer
*   **Option A (Lambda + API GW):** Chi phí cực rẻ, co giãn tốt nhưng giới hạn 15 phút chạy không phù hợp cho AI Engine phân tích CUR lịch sử lớn.
*   **Option B (ECS Fargate + ALB):** Không giới hạn thời gian chạy, phù hợp đóng gói AI. Nhược điểm là phát sinh chi phí cố định cho container chạy rỗng.
*   **Chosen (Serverless Hybrid):** Kết hợp cả hai. Lambda làm Orchestrator chạy batch nhanh, ECS Fargate làm Compute host AI Engine (chạy 2 task trên 2 AZs kết nối qua Internal ALB).

### 5.2 Database
*   **Option A (RDS PostgreSQL):** Truy vấn SQL mạnh nhưng chi phí duy trì cao (tối thiểu ~$15/tháng), không tối ưu ngân sách của CFO.
*   **Chosen (Amazon DynamoDB):** Thiết kế serverless hoàn toàn, ghi log tốc độ cao với chi phí bằng 0 ở quy mô nhỏ, tự động dọn dẹp qua TTL sau 90 ngày.

---

## 6. Scaling strategy
*   **Vertical:** Cấu hình cố định 1 vCPU và 2 GB RAM.
*   **Horizontal:** Tự động co giãn số lượng task bằng ECS Auto Scaling.
*   **Triggers:** Scale-up khi CPU >= 70% hoặc Request > 100 per task. Giới hạn Min = 2 tasks (2 AZs), Max = 10 tasks để tối ưu ngân sách.

---

## 7. Failure modes + recovery

| Failure | Detection | Recovery | RTO | RPO |
|---|---|---|---|---|
| Single task crash | ECS Container Health check | ECS tự động phát hiện và khởi động lại task mới để thay thế. | < 60s | 0 |
| AZ outage | CloudWatch Alarm / Route53 Health check | Internal ALB tự động ngắt định tuyến tới AZ gặp sự cố, đẩy 100% traffic sang AZ còn lại. | < 5s | 0 |
| API Gateway / SQS outage | CloudWatch Alarm / API Timeout | AI Engine chuyển sang cơ chế ghi đè log lỗi cục bộ và thực hiện retry (Exponential Backoff). | < 5min | < 1min |
| Region outage | External Synthetics Monitor | Định tuyến failover sang Backup Region (chế độ Design-only). | TBD | TBD |

---

## 8. Safe Containment & Dry-Run Mode

### 8.1 Ba nguyên tắc giới hạn cứng (3 Boundary Constraints)
Hệ thống FinOps Watch tuân thủ tuyệt đối các giới hạn an toàn để không ảnh hưởng đến hoạt động kinh doanh:
1. **NEVER terminate prod**: Tuyệt đối không tự động tắt, xóa hoặc thay đổi bất kỳ tài nguyên nào thuộc môi trường Production.
2. **NEVER delete data**: Tuyệt đối không xóa bất kỳ cơ sở dữ liệu (RDS/DynamoDB) hay file dữ liệu S3 của khách hàng ở mọi môi trường.
3. **NEVER modify IAM**: Tuyệt đối không tự động sửa đổi hoặc cập nhật phân quyền IAM hoặc Security Group ở runtime để bảo đảm an toàn bảo mật.

### 8.2 Các kịch bản ngăn chặn (Containment Patterns)
Hệ thống thiết kế 3 kịch bản ngăn chặn khác nhau tùy thuộc vào loại tài nguyên và mức độ tin cậy của thuật toán AI:
* **EC2 Auto-Stop (Implemented - Đang triển khai)**: Tự động gọi API dừng (Stop) các EC2 Instance được xác định là nhàn rỗi (idle) hoặc chi phí tăng bất thường trên môi trường Sandbox/Dev sau khi hết giờ làm việc.
* **RDS Auto-Stop (Designed - Bản thiết kế)**: Dừng (Stop) tạm thời các cơ sở dữ liệu RDS MySQL/PostgreSQL không phát sinh kết nối trên môi trường Sandbox/Dev để cắt giảm chi phí chạy rỗng.
* **Alert-only & Resource Tagging (Designed - Bản thiết kế)**: Gắn nhãn `FinOpsAlert=TRUE` lên tài nguyên có cảnh báo bất thường để CFO và kỹ sư dễ dàng nhận diện trên Dashboard, không can thiệp tắt máy đối với các tài nguyên nhạy cảm hoặc có confidence score của AI dưới 80%.

### 8.3 Chế độ chạy mô phỏng (Dry-Run Mode)
* **Bắt buộc đối với mọi kịch bản:** Toàn bộ 3 kịch bản ngăn chặn trên đều phải hỗ trợ tham số `dry_run = true` khi gọi xử lý.
* **Logic vận hành:** Khi kích hoạt dry-run mode, Lambda Delete Resource sẽ bỏ qua việc gọi API AWS để dừng tài nguyên thực tế. Thay vào đó, Lambda sẽ ghi nhận trạng thái mô phỏng thành công (`DRY_RUN_SUCCESS`) vào bảng DynamoDB Audit Trail, tạo cấu trúc rollback giả định, và gửi tin nhắn cảnh báo Slack dưới dạng: `[DRY-RUN] Phát hiện tài nguyên lãng phí. Hành động mô phỏng: Tắt RDS Instance database-dev-01.`
* **Mục đích:** Đảm bảo an toàn vận hành, cho phép đội ngũ kỹ sư kiểm thử độ chính xác của mô hình AI trước khi kích hoạt cơ chế tự động thực thi thật.

---

## Related documents

*   [03_security_design.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/03_security_design.md) - Thiết kế an ninh mạng và kiểm soát quyền IAM.
*   [04_deployment_design.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/04_deployment_design.md) - Pipeline triển khai CI/CD và cấu hình QuickSight.
*   [05_cost_analysis.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/05_cost_analysis.md) - Phân tích chi tiết mô hình chi phí hạ tầng.
*   [08_adrs.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/08_adrs.md) - Các quyết định kiến trúc cốt lõi.
