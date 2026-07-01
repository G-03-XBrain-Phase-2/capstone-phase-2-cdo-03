# Requirements Analysis - Task Force 2 - CDO cdo-03

Tài liệu này đặc tả chi tiết yêu cầu phi chức năng (NFR), ranh giới thiết kế, các câu hỏi nghiệp vụ và phân tích so sánh giải pháp của đội CDO cdo-03 trong dự án giám sát chi phí AWS (FinOps Watch).

## 1. Đề tài context (Bối cảnh đề tài)

Doanh nghiệp khách hàng vận hành theo mô hình phòng công nghệ gồm 12 squads phát triển với khoảng 80 kỹ sư phần mềm. Hệ thống hạ tầng chạy trên AWS Organizations với 6 tài khoản liên kết (linked accounts): prod-core (chạy sản phẩm chính), prod-payments (chạy thanh toán), staging (thử nghiệm tiền sản xuất), dev (phát triển), data-analytics (phân tích dữ liệu), và ml-research (nghiên cứu máy học).

Vấn đề cốt lõi phát sinh từ việc thiếu tầm nhìn liên tục về mặt chi phí và thiếu cơ chế phản ứng khẩn cấp. Trong tháng vừa qua, hóa đơn AWS của doanh nghiệp đã tăng đột biến 2.3 lần, từ mức trung bình 180,000 USD lên tới 420,000 USD. Nguyên nhân được xác định là do một cụm máy chủ phục vụ thử nghiệm (Sandbox) chạy rỗng liên tục suốt 18 ngày mà không có tải thực tế, gây lãng phí khoảng 7,000 USD. Khách hàng mong muốn xây dựng hệ thống FinOps Watch để tự động thu thập dữ liệu chi phí và hiệu năng (CUR và CloudWatch), chuyển giao cho AI Engine phân tích, phát sinh cảnh báo tới Slack, và tự động ngăn chặn (Safe Containment) các tài nguyên lãng phí trên môi trường Sandbox/Dev dưới sự kiểm soát chặt chẽ của CFO.

---

## 2. Infra non-functional requirements (Yêu cầu phi chức năng của hạ tầng)

Dựa trên yêu cầu của CFO và các tiêu chuẩn bảo mật doanh nghiệp, hạ tầng hệ thống phải đáp ứng các chỉ tiêu phi chức năng sau:

*   **Multi-tenant scale:** Đảm bảo khả năng chịu tải và mở rộng khi hệ thống tăng trưởng lên trên 50 tenants (tương đương với các AWS linked accounts hoặc các squads phát triển nội bộ).
*   **SLO p99 latency:** Thời gian phản hồi của API phát hiện bất thường từ AI Engine (/v1/detect) phải nhỏ hơn 2000ms. Trong điều kiện tích hợp E2E, hệ thống hướng tới p99 latency dưới 300ms đối với luồng đồng bộ.
*   **Availability:** Độ sẵn sàng hoạt động của hệ thống thu thập dữ liệu và API đạt mức tối thiểu 99.5%.
*   **Error rate:** Tỷ lệ lỗi yêu cầu gọi API của hệ thống giám sát nhỏ hơn 0.5% trong điều kiện vận hành bình thường.
*   **Cost per tenant/month:** Chi phí vận hành hạ tầng của chính hệ thống FinOps Watch phải nhỏ hơn 5 USD/tenant/tháng khi hoạt động ở quy mô 50 tenants.
*   **Onboarding SLA:** Thời gian thiết lập tự động để tích hợp và bắt đầu giám sát một Squad mới phải dưới 30 phút.
*   **Security baseline:** Tuân thủ nguyên tắc đặc quyền tối thiểu (Least Privilege Access), lưu trữ audit log tối thiểu 90 ngày nhằm đáp ứng các tiêu chuẩn kiểm soát của SOC2 Type II.
*   **Model Precision:** Độ chính xác của mô hình học máy đạt Precision >= 80% và False Positive Rate <= 10% trên dữ liệu lịch sử 3 tháng để tránh gây ra hiện tượng Alert Fatigue hoặc tắt nhầm tài nguyên đang hoạt động hợp lệ.
*   **Batch Cadence:** Chu kỳ quét dữ liệu được thiết lập là 24 giờ.

---

## 3. Differentiation angle (Góc cạnh kiến trúc khác biệt)

Nhóm CDO cdo-03 lựa chọn giải pháp kiến trúc mang tính đột phá: **Serverless-First kết hợp mạng 100% Private cách ly hoàn toàn (NAT-less VPC via VPC Endpoints) và Bất đồng bộ hóa qua hàng đợi SQS**. Thiết kế này mang lại sự vượt trội về cả mặt an ninh mạng lẫn hiệu quả tài chính:

*   **Kiến trúc mạng NAT-less Private VPC:** NAT Gateway tiêu chuẩn của AWS tiêu tốn phí cố định khá lớn (khoảng 32.85 USD/tháng cho mỗi NAT Gateway) chưa kể phí xử lý dữ liệu (0.045 USD/GB). Nhóm cdo-03 loại bỏ hoàn toàn Internet Gateway, Public Subnets và NAT Gateway khỏi VPC. Toàn bộ các tài nguyên như ECS Fargate AI Engine và Lambda Orchestrator được cô lập hoàn toàn trong mạng Private Subnet.
*   **Giao tiếp nội bộ qua VPC Endpoints:** Để các dịch vụ trong mạng private kết nối tới các API của AWS, hệ thống sử dụng 8 Interface VPC Endpoints (cho các dịch vụ sts, ec2, logs, athena, bedrock-runtime, sqs, ecr.api, ecr.dkr) và các Gateway Endpoints (cho S3 và DynamoDB). Nhằm tối ưu hóa chi phí cố định tối đa, chúng tôi loại bỏ Secrets Manager VPC Endpoint do ECS Fargate sử dụng IAM Roles kết nối trực tiếp với DynamoDB và S3 (không cần mật khẩu tĩnh), và Bedrock Runtime được gọi trực tiếp bằng SigV4 qua VPC endpoint riêng.
*   **Tách biệt các Lambda tương tác Slack ra ngoài VPC (Non-VPC):** Các Lambda Alert Processor và Lambda Delete Resource (Slack Callback Handler) được cấu hình chạy ngoài VPC (Non-VPC). Thiết kế này giúp các Lambda giao tiếp trực tiếp với internet công cộng để gọi Slack Webhooks và nhận Slack Callbacks hoàn toàn miễn phí mà không cần NAT Gateway.
*   **Cơ chế co giãn theo lịch (Scheduled Auto-Scaling) cho Fargate AI Engine:** Do nhu cầu phân tích chi phí chỉ chạy định kỳ một lần mỗi ngày (Daily Batch), chúng tôi cấu hình Application Auto Scaling để scale số lượng task của ECS Service ai-engine lên 1 lúc 01:55 UTC (chỉ 5 phút trước giờ chạy batch) và scale xuống 0 lúc 03:20 UTC sau khi batch hoàn thành. Cơ chế này giúp giảm chi phí Fargate chạy rỗng hàng tháng từ 35 USD xuống chỉ còn 2.77 USD/tháng.
*   **Bất đồng bộ hóa luồng cảnh báo qua SQS:** Lambda Orchestrator nhận kết quả phân tích bất thường từ AI Engine dưới dạng HTTP response đồng bộ và đẩy tin nhắn cảnh báo trực tiếp vào hàng đợi SQS Audit. Hàng đợi SQS kích hoạt Lambda Alert Processor (Non-VPC) ở ngoài VPC gửi thông báo Slack, giúp tách biệt luồng xử lý và tránh nghẽn mạng hoặc timeout.
*   **Biện hộ chu kỳ quét dữ liệu (Batch Cadence Trade-off):** Lựa chọn chu kỳ quét 24 giờ là tối ưu vì AWS CUR có độ trễ tự nhiên từ 8-24 giờ. Việc quét với tần suất ngắn hơn (như 12 giờ) không đem lại dữ liệu chi tiêu mới mà gây lãng phí năng lực tính toán và tăng chi phí gọi Bedrock API vô ích. Chu kỳ 24 giờ giúp làm mịn các đỉnh biến động ngắn hạn, giảm tỷ lệ báo động giả.

---

## 4. Comparison với 2 nhóm cùng task force

Qua khảo sát giải pháp thiết kế của các nhóm đối thủ, tiêu biểu là nhóm CDO CDO-06, chúng tôi rút ra các điểm so sánh công nghệ cốt lõi:

*   **Mô hình Compute cho AI Engine:** CDO-06 sử dụng AWS Lambda Container behind Private ALB để chạy AI Engine. Mặc dù Lambda giúp họ tránh được chi phí idle ban đầu, việc phân tích các file CUR lớn (có thể lên tới 500MB theo telemetry contract) qua Lambda sẽ gặp rủi ro rất lớn về hard timeout (giới hạn 15 phút của Lambda) và giới hạn bộ nhớ đệm. Nhóm cdo-03 sử dụng ECS Fargate giải quyết triệt để rủi ro timeout này mà vẫn duy trì chi phí Fargate cực kỳ thấp (~2.77 USD/tháng) thông qua cơ chế Scheduled Auto-Scaling.
*   **Mức độ tối ưu hóa VPC Endpoints:** CDO-06 duy trì Secrets Manager VPC Endpoint trong mạng riêng của họ, làm tăng chi phí cố định không cần thiết. cdo-03 loại bỏ Secrets Manager VPC Endpoint bằng cách áp dụng triệt để cơ chế xác thực IAM Roles cho DynamoDB và S3.
*   **Cơ chế điều phối:** CDO-06 sử dụng AWS Step Functions để điều phối luồng batch, làm tăng chi phí giao dịch (phí chuyển đổi trạng thái của Step Functions). cdo-03 sử dụng một Lambda Orchestrator đơn giản và tối ưu hóa chi phí tốt hơn trong Free Tier.
*   **Giao diện và Dashboard:** CDO-06 xây dựng một Custom Frontend lưu trữ trên S3, phân phối qua CloudFront kết hợp với Cognito để xác thực người dùng. Giải pháp này phát sinh nhiều Ops overhead để bảo trì frontend, quản lý Cognito. cdo-03 sử dụng Amazon QuickSight (fully managed serverless BI) cho phép cắm trực tiếp vào Athena và cung cấp dashboard tương tác kéo-thả trực quan cho CFO mà không cần viết code frontend.

---

## 5. Constraints (Các ràng buộc của dự án)

Hạ tầng và quy trình vận hành tuân thủ các giới hạn nghiêm ngặt sau:

*   **Cloud Provider:** Chỉ triển khai trên nền tảng AWS. Không sử dụng Multi-cloud.
*   **AWS Region:** Triển khai tập trung tại ap-southeast-1 (Singapore).
*   **Safe Containment Boundaries:**
    *   **NEVER terminate prod:** Không được phép tắt hoặc xóa tài nguyên thuộc môi trường Production.
    *   **NEVER delete data:** Không được phép xóa cơ sở dữ liệu hoặc các tệp tin S3 của khách hàng.
    *   **NEVER modify IAM:** Không tự động chỉnh sửa quyền hạn IAM hoặc Security Groups tại runtime.
*   **Demo Budget:** Ngân sách vận hành hệ thống thử nghiệm dưới 200 USD/tháng.
*   **Code Freeze:** Đóng băng toàn bộ mã nguồn đúng 08:00 AM ngày 02/07/2026.

---

## 6. Open questions (Các câu hỏi đã làm rõ)

Dưới đây là các câu hỏi đã được thống nhất giải quyết theo các bản hợp đồng mới nhất (ai-api-contract v1.5.0, deployment-contract v1.4.0, telemetry-contract v3.2.0):

### A. Câu hỏi dành cho Client (CFO/Mentor)
*   **Q1: Định dạng và vị trí dữ liệu CUR?**
    *   *Giải đáp:* File CUR thô được nén dưới dạng `.json.gz` lưu trữ tại bucket `company-cdo-{account_id}-telemetry`, được truyền tải sang AI Engine thông qua con trỏ `S3_POINTER`.
*   **Q2: Lựa chọn nguồn dữ liệu chi phí giữa CUR S3 và Cost Explorer API?**
    *   *Giải đáp:* Thống nhất sử dụng CUR S3 làm nguồn dữ liệu chính. Chỉ gọi Cost Explorer làm phương án dự phòng (fallback) khi CUR bị trễ quá 36 giờ (cờ `telemetry_delay_event = true`).
*   **Q3: Cơ chế can thiệp chéo tài khoản (Cross-Account Containment)?**
    *   *Giải đáp:* Lambda ở Hub Account thực hiện Assume Role sang Spoke Account thông qua IAM Role `containment-executor-role` để gọi API dừng tài nguyên lãng phí.
*   **Q4: Định nghĩa và lưu giữ nhật ký kiểm toán (Audit Trail)?**
    *   *Giải đáp:* Lưu trữ nhật ký kiểm toán trong bảng DynamoDB mã hóa KMS, phân định rõ ràng `AuditID` (UUID v4) và `AnomalyID` (ANM-...), tự động xóa sau 90 ngày bằng tính năng TTL để đạt tiêu chuẩn SOC2.

### B. Câu hỏi dành cho Nhóm AI (AIOps)
*   **Q5: Độ mịn của dữ liệu đầu vào gửi cho AI Engine?**
    *   *Giải đáp:* Gửi dữ liệu CUR chi tiết cấp tài nguyên (resource-level) thông qua `S3_POINTER` để AI Engine phân tích và đưa ra kế hoạch hành động.
*   **Q6: Cơ chế lưu trữ đặc trưng của AI?**
    *   *Giải đáp:* AI Engine sử dụng DynamoDB làm primary feature store (`finops-feature-store-{env}`) để lưu trữ rolling baseline chi phí, giảm thiểu độ trễ truy vấn xuống dưới 300ms.
*   **Q7: Cung cấp môi trường kiểm thử giả lập (Mock Endpoint)?**
    *   *Giải đáp:* Nhóm AI đã cung cấp mock endpoint đúng định dạng API contract v1.5.0 giúp CDO phát triển và tích hợp độc lập sớm.
