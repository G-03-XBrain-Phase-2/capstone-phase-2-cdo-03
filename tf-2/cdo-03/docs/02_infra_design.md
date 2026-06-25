# Infrastructure Design - Task Force 2 · CDO cdo-03

Tài liệu này đặc tả chi tiết thiết kế hạ tầng (Infrastructure Architecture) của hệ thống FinOps Watch do nhóm CDO cdo-03 triển khai. Hệ thống được xây dựng theo kiến trúc Serverless-First kết hợp Zero-NAT và Bất đồng bộ hóa qua hàng đợi tin nhắn nhằm tối ưu hóa chi phí vận hành và tăng cường bảo mật.

---

## 1. Architecture diagram

![Sơ đồ kiến trúc FinOps Watch CDO cdo-03](../public/Architect_2_page-0001.jpg)

*Caption: Sơ đồ kiến trúc hệ thống FinOps Watch CDO cdo-03 được triển khai Multi-AZ, tối ưu hóa chi phí với thiết kế Zero-NAT và liên kết bất đồng bộ qua hàng đợi SQS.*

### Các luồng hoạt động chính trong hệ thống (Main Operational Flows)

1. **Luồng 1: Định kỳ quét chi phí và gọi AI Engine (Scheduled Batch Analysis Flow):**
   - Amazon EventBridge định kỳ kích hoạt Lambda Orchestrator (nằm trong VPC).
   - Lambda Orchestrator thực hiện truy vấn dữ liệu chi tiêu thô (CUR) thông qua Amazon Athena và Amazon S3 (giao tiếp nội bộ an toàn bằng cách đi qua VPC Endpoints).
   - Sau khi tổng hợp xong dữ liệu đầu vào, Lambda Orchestrator gửi dữ liệu cost bằng HTTP POST tới Internal Application Load Balancer (ALB).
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
   - Nếu chữ ký hợp lệ, Lambda sẽ Assume Role sang tài khoản Dev (`Dev Account`) để thực thi dừng (Stop) tài nguyên hoặc hoàn tác (Start) tài nguyên thông qua các thư viện AWS API (`boto3`).
   - Kết quả thực thi được ghi nhận và cập nhật vào bảng DynamoDB để lưu vết kiểm toán phục vụ chuẩn SOC2.

---

## 2. Component table

| Component | AWS Service | Reason | Cost note |
|---|---|---|---|
| Compute | AWS Lambda & Amazon ECS Fargate | Lambda dùng cho Batch Orchestration và Alert Processing để tối ưu hóa chi phí chạy rỗng (pay-per-use). ECS Fargate host AI Engine nhằm cô lập hoàn toàn môi trường phân tích dữ liệu, tự động co giãn. | $0.169 / tenant / tháng |
| API entry | Amazon API Gateway (Private) & Internal ALB | API Gateway làm cổng tiếp nhận kết quả phân tích từ ECS đẩy vào SQS. Internal ALB chịu trách nhiệm cân bằng tải và định tuyến traffic từ Lambda Orchestrator vào các ECS Task ở 2 AZs. | $0.374 / tenant / tháng |
| Database | Amazon DynamoDB | Lưu trữ Audit Trail của các hành động ngăn chặn/hoàn tác và thông tin kiểm tra trùng lặp (Idempotency check). Hỗ trợ mã hóa KMS và tự động xóa bản ghi cũ bằng TTL. | $0.001 / tenant / tháng |
| Storage | Amazon S3 | Lưu trữ dữ liệu hóa đơn thô (S3 CUR bucket) phục vụ Athena và lưu trữ artifact model cho AI Engine. | $0.001 / tenant / tháng |
| Event bus | Amazon EventBridge & Amazon SQS | EventBridge kích hoạt cron schedule chạy batch. SQS làm hàng đợi trung gian nhận kết quả phân tích, giúp bất đồng bộ hóa luồng gửi alert và bảo vệ hệ thống khỏi quá tải. | $0.001 / tenant / tháng |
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

- **Option A (Lambda + API GW):** Ưu điểm là chi phí cực rẻ, tự động co giãn không giới hạn. Nhược điểm là giới hạn 15 phút không phù hợp nếu mô hình AI cần phân tích lượng CUR lịch sử khổng lồ.
- **Option B (ECS Fargate + ALB):** Ưu điểm là không bị giới hạn thời gian chạy, phù hợp với container đóng gói sẵn của AI. Nhược điểm là phát sinh chi phí cố định cho task chạy nền.
- **Chosen**: Kết hợp cả hai (Serverless Hybrid). Lambda làm Orchestrator chạy batch nhanh, ECS Fargate làm Compute host AI Engine (chạy 2 task trên 2 AZs kết nối qua Internal ALB).

### 5.2 Database

- **Option A (Amazon RDS PostgreSQL):** Khả năng truy vấn mạnh mẽ bằng SQL, thích hợp cho các quan hệ phức tạp. Nhược điểm là chi phí duy trì đắt đỏ (tối thiểu ~$15/tháng), vi phạm trực tiếp ngân sách của CFO.
- **Chosen**: Amazon DynamoDB. Thiết kế serverless hoàn toàn, ghi nhật ký kiểm toán nhanh với chi phí tiệm cận 0, hỗ trợ TTL tự động dọn dẹp dữ liệu cũ sau 90 ngày.

---

## 6. Scaling strategy

- **Vertical**: Không cấu hình (ECS Task được gán cứng ở mức 1 vCPU và 2 GB RAM).
- **Horizontal**: ECS Service Auto Scaling tự động tăng giảm số lượng task thực thi.
- **Triggers**: Scale-up khi CPU Utilization trung bình >= 70% hoặc số lượng Request vượt quá 100 per task. Giới hạn Min = 2 tasks (trên 2 AZs), Max = 10 tasks để kiểm soát ngân sách.

---

## 7. Failure modes + recovery

| Failure | Detection | Recovery | RTO | RPO |
|---|---|---|---|---|
| Single task crash | ECS Container Health check | ECS tự động phát hiện và khởi động lại task mới để thay thế. | < 60s | 0 |
| AZ outage | CloudWatch Alarm / Route53 Health check | Internal ALB tự động ngắt định tuyến tới AZ gặp sự cố, đẩy 100% traffic sang AZ còn lại. | < 5s | 0 |
| API Gateway / SQS outage | CloudWatch Alarm / API Timeout | AI Engine chuyển sang cơ chế ghi đè log lỗi cục bộ và thực hiện retry (Exponential Backoff). | < 5min | < 1min |
| Region outage | External Synthetics Monitor | Định tuyến failover sang Backup Region (chế độ Design-only). | TBD | TBD |

---

## Related documents

*   [03_security_design.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/03_security_design.md) - Thiết kế an ninh mạng và kiểm soát quyền IAM.
*   [04_deployment_design.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/04_deployment_design.md) - Pipeline triển khai CI/CD và cấu hình QuickSight.
*   [05_cost_analysis.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/05_cost_analysis.md) - Phân tích chi tiết mô hình chi phí hạ tầng.
*   [08_adrs.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/08_adrs.md) - Các quyết định kiến trúc cốt lõi.
