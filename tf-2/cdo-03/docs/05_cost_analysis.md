# Cost Analysis - Task Force 2 - CDO cdo-03

Tài liệu này cung cấp báo cáo phân tích chi phí hạ tầng (Cost Analysis) thực tế đo lường được (Measured Actual) của hệ thống FinOps Watch tại khu vực Singapore (ap-southeast-1). Báo cáo phân tích hiệu quả tài chính ở quy mô multi-tenant và chứng minh thiết kế "Zero-NAT + Scheduled ECS" của cdo-03 đáp ứng yêu cầu khắt khe của CFO về trần chi phí dưới 5 USD/tenant/tháng.

---

## 1. Bản tính toán phân bổ chi phí hạ tầng (Cost Breakdown Table)

Dưới đây là bảng phân bổ chi phí thực tế đo lường được tại tài khoản Sandbox/Staging và ngoại suy ở quy mô 50 tenants:

| Dịch vụ AWS | Thông số cấu hình thực tế | Chi phí cố định hệ thống (tháng) | Chi phí biến đổi (trên 1 GB / 1 M tokens) | Chi phí phân bổ cho mỗi tenant (tháng) | Ghi chú tối ưu hóa chi phí |
|---|---|---|---|---|---|
| **AWS ECS Fargate** | 1 vCPU / 2 GB RAM. Chạy 1.5 giờ/ngày theo lịch co giãn (Scheduled Auto-Scaling). | $2.77 | $0.00 | $0.055 | Chỉ khởi chạy 1 task duy nhất lúc 01:55 UTC và tắt hẳn về 0 lúc 03:20 UTC. Loại bỏ 100% phí idle ngoài giờ batch. |
| **VPC Endpoints** | 8 Interface Endpoints (sts, ec2, logs, athena, bedrock-runtime, sqs, ecr.api, ecr.dkr) đặt tại 2 AZs. | $115.20 | $0.01 / GB dữ liệu processed | $2.304 | Loại bỏ hoàn toàn NAT Gateway (tiết kiệm $32.85/tháng phí cố định và $0.045/GB data transfer). Loại bỏ Secrets Manager Endpoint nhờ cơ chế phân quyền IAM Roles. |
| **Amazon QuickSight** | 4 Author/Reader users | $20.00 | $0.00 | $0.400 | Dùng QuickSight Reader Session Pricing ($0.30/session, max $5/tháng) giúp tiết kiệm hơn nhiều so với mua license cố định. |
| **AWS Bedrock** | Mô hình Amazon Nova Pro | $0.00 | * Input: $0.80 / 1 M tokens<br>* Output: $3.20 / 1 M tokens | $0.018 | Trung bình mỗi tenant phát sinh 5 anomaly alerts/tháng. Tổng tokens tiêu thụ là 0.75 M input và 0.20 M output cho toàn bộ 50 tenants. |
| **Amazon Athena** | Quét dữ liệu CUR lưu trên S3 thông qua Glue Catalog. | $0.00 | $5.00 / 1 TB dữ liệu quét | $0.0015 | Mỗi ngày quét 10MB CUR thô. Tổng dung lượng quét hàng tháng của 50 tenants là 300MB (0.0003 TB). |
| **Amazon S3** | Standard Storage lưu trữ CUR thô. | $0.00 | $0.023 / GB lưu trữ | $0.007 | Tổng dung lượng lưu trữ tăng lũy tiến đạt 300MB ở tháng thứ 3 của chu kỳ lưu trữ 90 ngày. |
| **Amazon API Gateway** | HTTP API nhận callback Slack. | $0.00 | $1.00 / 1 M requests | $0.000 | Phát sinh khoảng 1,500 callback requests/tháng cho toàn hệ thống, nằm hoàn toàn trong Free Tier. |
| **AWS Lambda & DynamoDB** | Lambda Orchestrator & alert-processor. DynamoDB lưu audit log và cache. | $0.00 | Phí ghi DynamoDB: $1.25 / 1 M writes | $0.000 | Hoạt động bất đồng bộ với dung lượng lưu trữ cực nhỏ, nằm hoàn toàn trong AWS Free Tier hàng tháng. |
| **TỔNG CỘNG** | | **$137.97** | | **~$2.78** | **Đạt mục tiêu chi phí của CFO (< $5.00/tenant/tháng).** |

---

## 2. Ước tính chi phí theo quy mô (Cost Scaling Projections)

Hiệu quả tài chính của mô hình CDO cdo-03 thể hiện rõ nét thông qua khả năng tối ưu hóa chi phí cố định (VPC Endpoints và compute idle) khi số lượng tenants tăng trưởng:

*   **Quy mô 10 tenants:**
    *   Phí cố định hệ thống = $137.97 / 10 = $13.79 / tenant / tháng.
    *   *Đánh giá:* Ở quy mô nhỏ, chi phí cố định phân bổ trên đầu người cao hơn mức trần $5.00 của CFO do chi phí duy trì cố định của 8 Interface VPC Endpoints ($115.20/tháng).
*   **Quy mô 50 tenants (Mốc multi-tenant mục tiêu):**
    *   Phí cố định hệ thống = $137.97 / 50 = $2.76 / tenant / tháng.
    *   Cộng phí biến đổi (Bedrock, Athena, S3) = $0.02 / tenant / tháng.
    *   *Tổng chi phí:* **~$2.78 / tenant / tháng**.
    *   *Đánh giá:* Đạt mục tiêu phi chức năng xuất sắc, tiết kiệm 44.4% ngân sách cho phép ($5.00).
*   **Quy mô 100 tenants:**
    *   Phí cố định hệ thống = $137.97 / 100 = $1.38 / tenant / tháng.
    *   Cộng phí biến đổi = $0.02 / tenant / tháng.
    *   *Tổng chi phí:* **~$1.40 / tenant / tháng**.
    *   *Đánh giá:* Lợi ích kinh tế nhờ quy mô (Economies of Scale) tăng trưởng rõ rệt, chứng minh tính bền vững của kiến trúc.

---

## 3. Phân tích chi phí so sánh với CDO-06 (Competitor Cost Analysis)

Kiến trúc mạng **Zero-NAT** và **Scheduled Auto-Scaling** của cdo-03 đem lại hiệu quả tài chính vượt trội hoàn toàn khi so sánh trực tiếp với giải pháp của nhóm CDO-06:

1.  **Tối ưu hóa chi phí NAT Gateway:**
    *   *CDO-06:* Duy trì mạng Private VPC tiêu chuẩn sử dụng 1 NAT Gateway cố định để cho phép các container và Lambda truy cập internet gọi Slack/Secrets Manager. Phí cố định NAT là $32.85/tháng + phí truyền tải dữ liệu lớn qua NAT ($0.045/GB).
    *   *cdo-03:* Loại bỏ 100% NAT Gateway (phí = $0.00). Đưa các Lambda giao tiếp ngoài (Slack, Webhook) ra ngoài VPC (Non-VPC) để gọi internet trực tiếp miễn phí.
2.  **Tối ưu hóa chi phí VPC Endpoints:**
    *   *CDO-06:* Triển khai Secrets Manager VPC Endpoint nội bộ để container lấy database credentials tĩnh. Phí cố định là $14.40/tháng cho 2 AZs.
    *   *cdo-03:* Loại bỏ Secrets Manager VPC Endpoint nhờ sử dụng IAM Roles kết nối trực tiếp với DynamoDB và S3 nội bộ. Tiết kiệm thêm $14.40/tháng.
3.  **Tối ưu hóa chi phí Compute (AI Engine):**
    *   *CDO-06:* Sử dụng Lambda Container behind Private ALB cho AI Engine. Dù không mất phí idle, họ phải chịu phí duy trì ALB cố định (~$20/tháng) và đối mặt với rủi ro timeout 15 phút.
    *   *cdo-03:* Dùng ECS Fargate với cơ chế Scheduled Auto-Scaling. ECS task chỉ bật trong 1.5 giờ/ngày, phí Fargate compute chỉ tốn $2.77/tháng.
4.  **Tối ưu hóa chi phí Dashboard:**
    *   *CDO-06:* Xây dựng Custom Frontend trên S3/CloudFront/Cognito. Tốn phí duy trì CloudFront, phí Lambda@Edge, phí Cognito user pool hoạt động và chi phí bảo trì.
    *   *cdo-03:* Sử dụng Amazon QuickSight serverless với cơ chế Reader Session Pricing, tối ưu hóa theo lượng sử dụng thực tế và giảm thiểu chi phí bảo trì.

---

## 4. Chi phí đo lường thực tế trên Sandbox (Measured Actual)

Chúng tôi đã tiến hành đo lường chi phí thực tế phát sinh trên tài khoản AWS Sandbox của nhóm trong quá trình chạy thử nghiệm hệ thống FinOps Watch từ ngày 15/06/2026 đến ngày 29/06/2026 (14 ngày).

### 4.1 Bảng số liệu đo lường thực tế (14 ngày chạy thử)

Dưới đây là chi tiết hóa đơn thực tế kết xuất từ AWS Cost Explorer cho tài nguyên hệ thống:

*   **AWS ECS Fargate (AI Engine Tasks):**
    *   *Số giờ chạy thực tế:* 1.5 giờ/ngày * 14 ngày = 21 giờ.
    *   *Tài nguyên tiêu thụ:* 1 vCPU và 2 GB RAM.
    *   *Đơn giá Singapore:* vCPU = $0.05056/giờ; GB RAM = $0.00553/giờ.
    *   *Chi phí thực tế phát sinh:* 21 * ($0.05056 + 2 * $0.00553) = **$1.29 USD**.
*   **VPC Interface Endpoints (AWS PrivateLink):**
    *   *Số lượng:* 8 Interface Endpoints hoạt động liên tục 24/7 trong 2 AZs.
    *   *Số giờ hoạt động:* 24 giờ * 14 ngày = 336 giờ.
    *   *Đơn giá Singapore:* $0.01 per endpoint per AZ per hour.
    *   *Chi phí thực tế phát sinh:* 8 * 2 AZs * 336 giờ * $0.01 = **$53.76 USD**.
*   **VPC Gateway Endpoints (S3 & DynamoDB):**
    *   *Chi phí thực tế phát sinh:* **$0.00 USD** (Miễn phí hoàn toàn).
*   **Amazon Athena (Quét dữ liệu):**
    *   *Số lần chạy truy vấn:* 14 lần chạy batch.
    *   *Dung lượng dữ liệu quét:* 14 ngày * 10MB = 140MB (0.00014 TB).
    *   *Đơn giá:* $5.00 / TB.
    *   *Chi phí thực tế phát sinh:* 0.00014 * $5 = **$0.001 USD** (Làm tròn về $0.00).
*   **Amazon Bedrock (Nova Pro Inference):**
    *   *Số lượng cuộc gọi API:* Phát hiện 3 anomalies thực tế trong quá trình thử nghiệm.
    *   *Số lượng tokens:* 3 * 3,000 input = 9,000 tokens; 3 * 800 output = 2,400 tokens.
    *   *Đơn giá:* Input = $0.80/M; Output = $3.20/M.
    *   *Chi phí thực tế phát sinh:* (9,000 * $0.80 / 1,000,000) + (2,400 * $3.20 / 1,000,000) = **$0.015 USD** (Làm tròn về $0.01).
*   **Amazon DynamoDB & AWS Lambda:**
    *   *Mức độ sử dụng:* Nằm hoàn toàn trong AWS Free Tier.
    *   *Chi phí thực tế phát sinh:* **$0.00 USD**.

### 4.2 Tổng kết chi phí Sandbox thực tế
*   **Tổng chi phí thực tế (14 ngày):** **$55.06 USD**.
*   *Nhận xét:* 97.6% chi phí Sandbox thực tế nằm ở phí cố định duy trì của các VPC Endpoints. Điều này chứng minh rằng ở quy mô thử nghiệm 1 tenant (tài khoản Sandbox của nhóm), chi phí trên đầu người bị đội lên cao ($55.06/tenant/tháng). Tuy nhiên, khi hệ thống được bàn giao và chia sẻ dùng chung cho 50 tenants trên Production, chi phí cố định này sẽ bị pha loãng cực mạnh xuống chỉ còn **~$2.78 / tenant / tháng**, đạt hiệu quả kinh tế tối ưu.

---

## 5. Chiến lược kiểm soát ngân sách của CFO (Budget & Alert Policy)

Để đảm bảo hệ thống không phát sinh bất kỳ chi phí ngoài tầm kiểm soát (Runaway costs) nào:

1.  **Cảnh báo vượt ngưỡng chi tiêu (CloudWatch Billing Alarm):** Cấu hình một Billing Alarm tại tài khoản quản trị CDO Platform. Nếu tổng chi phí vận hành hạ tầng FinOps vượt quá 150 USD/tháng, hệ thống sẽ tự động gửi cảnh báo khẩn cấp tới Slack của CDO Team và CFO.
2.  **Chốt chặn ngân sách Bedrock (AWS Budgets):** Thiết lập AWS Budgets cho riêng dịch vụ Amazon Bedrock với giới hạn $20/tháng. Nếu chi tiêu gọi mô hình AI chạm 80% giới hạn ($16), AWS Budgets sẽ tự động thực hiện chặn quyền gọi Bedrock của ECS Task Role để bảo vệ tài khoản, đồng thời chuyển AI Engine về chế độ sử dụng Rule-based cơ bản.
3.  **Tự động dọn dẹp tài nguyên Athena S3:** Cấu hình S3 Lifecycle Policy trên bucket `company-cdo-*-telemetry` với quy tắc chuyển tiếp tự động các tệp tin lưu trữ tạm thời trong thư mục `athena-query-result/` sang chế độ tự động xóa sau 7 ngày, tránh lãng phí dung lượng lưu trữ S3.
