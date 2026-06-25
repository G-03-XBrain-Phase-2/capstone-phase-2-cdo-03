# Requirements Analysis - Task Force 2 · CDO cdo-03

<!-- Doc owner: cdo-03 leader
     Status: Draft (W11 T2-T3)
     Word target: 800-1500 từ -->

## 1. Đề tài context (Bối cảnh đề tài)
Khách hàng là **CFO của công ty quy mô trung bình (mid-size)** đang chạy multi-account AWS (12 squads, 80 kỹ sư). Hiện tại, doanh nghiệp thiếu tầm nhìn chi phí liên tục (no continuous cost visibility).

**Vấn đề cốt lõi:**
Tháng trước, hóa đơn AWS tăng đột biến **2.3 lần** (từ ~$180,000 lên ~$420,000). Sau một tuần tìm kiếm thủ công, đội tài chính phát hiện một cụm máy chủ thử nghiệm (training cluster) ở Sandbox chạy rỗng liên tục 18 ngày, gây lãng phí ~$7,000 ($400/ngày).

**Mục tiêu giải pháp:**
Xây dựng nền tảng hạ tầng **FinOps Watch** nhằm:
1. Tự động thu thập dữ liệu chi phí (S3 CUR và Cost Explorer API).
2. Tích hợp AI Engine để phát hiện bất thường chi phí (anomaly detection).
3. Gửi cảnh báo thông minh đến đội Tài chính và Kỹ thuật qua Slack.
4. Thực thi ngăn chặn an toàn (Safe Containment) ở Sandbox/Dev và cung cấp Dashboard cho Tài chính.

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

1. **Zero-NAT Cost Optimization (Tối ưu hóa chi phí loại bỏ NAT):** NAT Gateway có chi phí cố định tối thiểu khá cao (~$32/tháng/NAT) và phí xử lý dữ liệu ($0.045/GB). Để giải quyết triệt để vấn đề này, cdo-03 đưa toàn bộ các Lambda thực hiện nhiệm vụ gọi ra bên ngoài (bắn Alert sang Slack và thực hiện hành động ngăn chặn/hoàn tác từ Slack Callback) ra **ngoài VPC (Non-VPC)**. Các Lambda này có thể truy cập internet công cộng để gọi webhook/API trực tiếp và hoàn toàn miễn phí.
2. **VPC Endpoints cho lưu lượng nội bộ:** Các tài nguyên nhạy cảm (ECS Fargate AI Engine, Lambda Orchestrator) được giữ hoàn toàn trong Private Subnets của VPC và truy cập các dịch vụ AWS managed (S3, Athena, DynamoDB, Secrets Manager, ECR, API Gateway) qua **VPC Endpoints (AWS PrivateLink)**.
3. **Bất đồng bộ hóa qua API Gateway và SQS:** ECS Fargate sau khi xử lý xong sẽ gửi kết quả bằng HTTP POST nội bộ đến Private API Gateway, từ đó tích hợp trực tiếp đẩy thẳng vào SQS. SQS sẽ kích hoạt Lambda Alert Processor (nằm ngoài VPC) để gửi thông báo Slack. Việc này giúp tách biệt luồng xử lý của AI Engine và luồng gửi cảnh báo, tránh rủi ro quá tải hoặc timeout.
4. **Biện hộ chu kỳ quét dữ liệu (Batch Cadence Trade-off Defense):** Nhóm quyết định lựa chọn chu kỳ chạy batch **24 giờ** (Daily Batch) thay vì 12 giờ hoặc 48 giờ dựa trên sự đánh đổi kỹ lưỡng:
   * *Độ tươi của dữ liệu (Data Freshness) và Tốc độ phát hiện (Detection Speed):* AWS Cost and Usage Report (CUR) được AWS ghi ra S3 với độ trễ tự nhiên từ 8 đến 24 giờ. Do đó, việc thiết lập chu kỳ quét ngắn hơn (ví dụ: 12 giờ) không giúp hệ thống có được dữ liệu chi phí mới hơn từ CUR, mà chỉ làm lãng phí số lần gọi API và ECS compute.
   * *Rủi ro báo động giả (False Positive Risk):* Chu kỳ 24 giờ cho phép dữ liệu chi tiêu và CloudWatch metrics được tổng hợp và làm mịn trong một ngày trọn vẹn, giúp mô hình AI Engine tránh việc đánh nhãn nhầm các đỉnh tăng tải ngắn hạn (transient workload spike) làm cảnh báo sai tới CFO.
   * *Tối ưu hóa chi phí vận hành:* Giảm tần suất gọi Bedrock API để phân tích suy diễn xuống 1 lần/ngày giúp tiết kiệm đáng kể chi phí token, duy trì chi phí hạ tầng ở mức tối thiểu dưới $5/tenant/tháng theo yêu cầu của khách hàng.

---

## 4. Comparison với 2 nhóm cùng task force

*(Mục này sẽ được điền sau khi khảo sát hướng đi công nghệ của nhóm CDO đối thủ cùng Task Force 2).*

---

## 5. Constraints (Các ràng buộc của dự án)

Hạ tầng và quá trình triển khai phải tuân thủ nghiêm ngặt các giới hạn và quy định sau:

*   **Ràng buộc môi trường (Cloud Provider):** Chỉ sử dụng các dịch vụ của **AWS (Amazon Web Services)**. Không triển khai Multi-cloud.
*   **Vùng triển khai (AWS Region):** Triển khai tập trung tại vùng **`ap-southeast-1`** (Singapore).
*   **Hạn chế quyền hạn tối cao (Safe Containment Boundaries):**
    *   **NEVER terminate prod:** Tuyệt đối không tự động tắt/xóa bất kỳ tài nguyên nào trên môi trường Production.
    *   **NEVER delete data:** Tuyệt đối không xóa dữ liệu (S3, Database) của khách hàng ở bất kỳ môi trường nào.
    *   **NEVER modify IAM:** Không tự động thay đổi các cấu hình phân quyền IAM của hệ thống.
*   **Ngân sách thử nghiệm (Demo Budget):** Giới hạn chi phí hạ tầng demo không vượt quá **$200/tháng** (hoặc mức giới hạn tài khoản sandbox).
*   **Thời hạn Code Freeze:** Đúng **08:00 AM ngày Thứ 5 (02/07/2026)**. Mọi commit code hạ tầng sau giờ này sẽ không được ghi nhận.

---

## 6. Open questions (Các câu hỏi cần làm rõ với Client và nhóm AI)

Đây là các câu hỏi chưa rõ thông tin kỹ thuật cần được phỏng vấn làm rõ trong giai đoạn thiết kế (W11 T2-T3):

### A. Câu hỏi dành cho Client (CFO/Mentor)
*   [ ] **Q1:** Định dạng file CUR thô trên S3 là gì? Đường dẫn S3 chứa dữ liệu lịch sử 3 tháng để backtest ở đâu?
*   [ ] **Q2:** Client chấp nhận trả phí gọi Cost Explorer API ($0.01/request) để lấy dữ liệu nhanh hay chỉ dùng CUR S3 (trễ 8-24h)?
*   [ ] **Q3:** Cơ chế phân biệt chi phí giữa các Squad dựa trên AWS Multi-account hay Resource Tagging? Quy định đặt tên tag cụ thể là gì?
*   [ ] **Q4:** Muốn cơ chế thực thi ngăn chặn (Containment) trên Sandbox chạy tự động hoàn toàn hay cần phê duyệt (Approval Gate) trên Slack?
*   [ ] **Q5:** Nhật ký kiểm toán (Audit Trail) có bắt buộc lưu khóa cứng trên S3 Object Lock không, hay có thể lưu ở DynamoDB mã hóa KMS?

### B. Câu hỏi dành cho Nhóm AI (AIOps)
*   [ ] **Q6:** AI Engine yêu cầu dữ liệu đầu vào dạng thô chi tiết (line-item CUR) hay dữ liệu đã tổng hợp (aggregated)?
*   [ ] **Q7:** Nhóm AI deploy AI Engine dạng Docker container chạy trên ECS Fargate hay AWS Lambda? AI có cần database riêng để lưu baseline không?
*   [ ] **Q8:** Nhóm AI có cam kết deploy bản API giả lập (Mock Endpoint) đúng định dạng request/response để CDO tích hợp trước không?
