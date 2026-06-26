# Requirements Analysis - Task Force 2 · CDO cdo-03

<!-- Doc owner: cdo-03 leader
     Status: Draft (W11 T2-T3)
     Word target: 800-1500 từ -->

## 1. Đề tài context (Bối cảnh đề tài)
Khách hàng là CFO doanh nghiệp quy mô trung bình chạy multi-account AWS (12 squads, 80 kỹ sư) đang thiếu tầm nhìn chi phí liên tục.

**Vấn đề cốt lõi:**
Hóa đơn AWS tháng trước tăng vọt 2.3 lần (từ ~$180,000 lên ~$420,000) do một cụm máy chủ Sandbox chạy rỗng 18 ngày, lãng phí ~$7,000.

**Mục tiêu giải pháp:**
Xây dựng nền tảng hạ tầng FinOps Watch để tự động thu thập CUR S3; tích hợp AI Engine phát hiện bất thường; gửi cảnh báo qua Slack; thực thi ngăn chặn (Safe Containment) ở Sandbox/Dev và cung cấp Dashboard cho Tài chính.

---

## 2. Infra non-functional requirements (Yêu cầu phi chức năng của hạ tầng)

Dưới đây là các yêu cầu phi chức năng của hạ tầng được trích xuất từ yêu cầu của Client (CFO) và các tiêu chuẩn vận hành:

| NFR | Target (Chỉ tiêu) | Justification (Cơ sở xác định) |
|---|---|---|
| **Multi-tenant scale** | >= 50 tenants (squads/accounts) | Yêu cầu mở rộng trong tương lai của hệ thống Organizations doanh nghiệp. |
| **SLO p99 latency** | < 2000ms | Thời gian phản hồi của API phát hiện bất thường từ AI Engine (sẽ thống nhất chi tiết trong API Contract). |
| **Availability** | >= 99.5% | Cam kết mức độ hoạt động ổn định của hệ thống giám sát. |
| **Error rate** | < 0.5% | Tỷ lệ lỗi cuộc gọi API của hệ thống giám sát. |
| **Cost per tenant/month** | < $5 / tenant / month | Mục tiêu tối ưu chi phí hạ tầng của chính hệ thống FinOps Watch (được đo lường thực tế vào Tuần 12). |
| **Onboarding SLA** | < 30 phút | Thời gian tự động thiết lập quyền giám sát và phân bổ tài nguyên cho một Squad mới. |
| **Security baseline** | IAM least-privilege & Audit log >= 90 ngày | Đảm bảo an toàn hạ tầng và tuân thủ các kiểm soát của chuẩn SOC2 Type II. |
| **Model Precision** | Precision >= 80%, FP <= 10% | Đảm bảo độ tin cậy của mô hình học máy trên dữ liệu backtest 3 tháng để tránh báo động giả. |
| **Batch Cadence** | 24 giờ | Chu kỳ quét dữ liệu được chọn tối ưu để cân bằng chi phí vận hành và tính kịp thời. |

---

## 3. Differentiation angle (Góc cạnh kiến trúc khác biệt)

Nhóm CDO cdo-03 lựa chọn mô hình kiến trúc **Serverless-First kết hợp Zero-NAT và Bất đồng bộ hóa (Asynchronous Decoupling via SQS & API Gateway)**. Điểm cốt lõi là tối ưu hóa tuyệt đối cả về mặt bảo mật mạng (Network Isolation) lẫn chi phí vận hành cố định (Zero-NAT Cost Optimization):

1. **Zero-NAT Cost Optimization (Tối ưu hóa chi phí loại bỏ NAT):** NAT Gateway có phí cố định khá cao (~$32/tháng) và phí xử lý dữ liệu ($0.045/GB). Nhóm đưa các Lambda giao tiếp với bên ngoài (Slack Webhook, Slack Callback) ra ngoài VPC (Non-VPC) để gọi webhook/API trực tiếp hoàn toàn miễn phí.
2. **VPC Endpoints cho lưu lượng nội bộ:** Các tài nguyên nhạy cảm (ECS Fargate AI Engine, Lambda Orchestrator) được giữ hoàn toàn trong Private Subnets của VPC và truy cập các dịch vụ AWS managed (S3, Athena, DynamoDB, Secrets Manager, ECR, API Gateway) qua **VPC Endpoints (AWS PrivateLink)**.
3. **Bất đồng bộ hóa qua API Gateway và SQS:** ECS Fargate sau khi xử lý xong sẽ gửi kết quả bằng HTTP POST nội bộ đến Private API Gateway, từ đó tích hợp trực tiếp đẩy thẳng vào SQS. SQS sẽ kích hoạt Lambda Alert Processor (nằm ngoài VPC) để gửi thông báo Slack. Việc này giúp tách biệt luồng xử lý của AI Engine và luồng gửi cảnh báo, tránh rủi ro quá tải hoặc timeout.
4. **Biện hộ chu kỳ quét dữ liệu (Batch Cadence Trade-off Defense):** Lựa chọn chu kỳ quét 24 giờ (Daily Batch) để cân bằng giữa chi phí và tính kịp thời:
   * *Độ tươi dữ liệu:* AWS CUR có độ trễ tự nhiên 8-24 giờ, chu kỳ ngắn hơn (như 12 giờ) không mang lại dữ liệu mới mà gây lãng phí tính toán.
   * *Rủi ro báo động giả:* Chu kỳ 24 giờ giúp làm mịn dữ liệu, tránh cảnh báo sai do các đỉnh tăng tải ngắn hạn.
   * *Tối ưu chi phí:* Giảm tần suất gọi Bedrock API giúp tiết kiệm chi phí token, duy trì chi phí hạ tầng dưới $5/tenant/tháng.

---

## 4. Comparison với 2 nhóm cùng task force

*(Mục này sẽ được điền sau khi khảo sát hướng đi công nghệ của nhóm CDO đối thủ cùng Task Force 2).*

---

## 5. Constraints (Các ràng buộc của dự án)

Hạ tầng và quá trình triển khai tuân thủ các quy định sau:

*   **Cloud Provider:** Chỉ sử dụng AWS. Không triển khai Multi-cloud.
*   **AWS Region:** Triển khai tập trung tại `ap-southeast-1` (Singapore).
*   **Safe Containment Boundaries:**
    *   **NEVER terminate prod:** Không tự động tắt/xóa tài nguyên Production.
    *   **NEVER delete data:** Không xóa dữ liệu khách hàng (S3, Database).
    *   **NEVER modify IAM:** Không tự động thay đổi cấu hình phân quyền IAM.
*   **Demo Budget:** Không vượt quá $200/tháng.
*   **Code Freeze:** Đúng 08:00 AM ngày 02/07/2026.

---

## 6. Open questions (Các câu hỏi cần làm rõ với Client và nhóm AI)

Đây là các câu hỏi chưa rõ thông tin kỹ thuật đã được thống nhất giải quyết theo đặc tả hợp đồng mới nhất (ai-api-contract v1.5.0, deployment-contract v1.4.0, telemetry-contract v3.2.0):

### A. Câu hỏi dành cho Client (CFO/Mentor)
*   [x] **Q1:** Định dạng file CUR thô trên S3 là gì? Đường dẫn S3 chứa dữ liệu lịch sử 3 tháng để backtest ở đâu?
    * *Giải quyết:* File CUR thô nén dạng `.json.gz` (hoặc định dạng tương đương) lưu tại bucket `company-cdo-{account_id}-telemetry`, được AI Engine tải về và phân tích qua con trỏ `S3_POINTER`.
*   [x] **Q2:** Client chấp nhận trả phí gọi Cost Explorer API ($0.01/request) để lấy dữ liệu nhanh hay chỉ dùng CUR S3 (trễ 8-24h)?
    * *Giải quyết:* Thống nhất chỉ dùng dữ liệu CUR thông qua S3 (`S3_POINTER`) để tối ưu hóa chi phí gọi API và chạy batch cadence 24 giờ.
*   [x] **Q3:** Cơ chế phân biệt chi phí giữa các Squad dựa trên AWS Multi-account hay Resource Tagging? Quy định đặt tên tag cụ thể là gì?
    * *Giải quyết:* Phân biệt bằng tag `user:environment` (nhận giá trị `prod`, `staging`, `dev`, `sandbox`, v.v.). Các tài nguyên không gắn tag sẽ nhận giá trị `unknown` hoặc `null` trong payload để phát hiện `untagged_spend`.
*   [x] **Q4:** Muốn cơ chế thực thi ngăn chặn (Containment) trên Sandbox chạy tự động hoàn toàn hay cần phê duyệt (Approval Gate) trên Slack?
    * *Giải quyết:* Thực thi tự động trên Sandbox và gửi thông tin kèm nút tương tác phê duyệt/hoàn tác (Rollback) trực tiếp tới kênh Slack ChatOps `#finops-alert-engineering`.
*   [x] **Q5:** Nhật ký kiểm toán (Audit Trail) có bắt buộc lưu khóa cứng trên S3 Object Lock không, hay có thể lưu ở DynamoDB mã hóa KMS?
    * *Giải quyết:* Cho phép lưu trữ Audit Trail trong DynamoDB (mã hóa KMS), hỗ trợ phân rã `AuditID` (UUID v4) và `AnomalyID` (ANM-...) và có cơ chế Idempotency chống trùng lặp.

### B. Câu hỏi dành cho Nhóm AI (AIOps)
*   [x] **Q6:** AI Engine yêu cầu dữ liệu đầu vào dạng thô chi tiết (line-item CUR) hay dữ liệu đã tổng hợp (aggregated)?
    * *Giải quyết:* Dữ liệu CUR nén nguyên bản (thô chi tiết) được gửi qua `S3_POINTER` cho AI Engine để tiến hành phân tích chi tiết.
*   [x] **Q7:** Nhóm AI deploy AI Engine dạng Docker container chạy trên ECS Fargate hay AWS Lambda? AI có cần database riêng để lưu baseline không?
    * *Giải quyết:* AI Engine chạy dưới dạng Docker container trên ECS Fargate trong Private Subnet. AI Engine sử dụng DynamoDB làm Primary Feature Store và S3 làm fallback.
*   [x] **Q8:** Nhóm AI có cam kết deploy bản API giả lập (Mock Endpoint) đúng định dạng request/response để CDO tích hợp trước không?
    * *Giải quyết:* Nhóm AI cam kết deploy mock endpoints đúng chuẩn API contract v1.5.0 giúp CDO tích hợp độc lập và chạy thử nghiệm sớm.
