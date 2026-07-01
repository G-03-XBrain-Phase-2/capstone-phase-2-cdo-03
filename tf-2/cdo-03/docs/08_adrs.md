# Architecture Decision Records (ADRs) - Task Force 2 - CDO cdo-03

Tài liệu này lưu giữ lịch sử các quyết định kiến trúc cốt lõi (ADRs) của hệ thống FinOps Watch do đội CDO cdo-03 triển khai. Các quyết định này đóng vai trò làm nền tảng kỹ thuật định hình cấu trúc hệ thống, đảm bảo tính bền vững, bảo mật và hiệu quả kinh tế.

---

## Trạng thái các quyết định (Status Map)

*   **ADR-001:** Sử dụng kiến trúc Serverless-First cho luồng xử lý và AWS ECS Fargate cho AI Engine -> **Accepted**
*   **ADR-002:** Sử dụng Amazon DynamoDB làm cơ sở dữ liệu duy nhất cho Audit Trail và cache -> **Accepted**
*   **ADR-003:** Triển khai cơ chế Slack ChatOps tích hợp trực tiếp để tương tác phê duyệt can thiệp -> **Accepted**
*   **ADR-004:** Chuyển sang kiến trúc mạng VPC hoàn toàn riêng tư không có NAT Gateway (Zero-NAT / NAT-less VPC via VPC Endpoints) -> **Accepted**
*   **ADR-005:** Áp dụng cơ chế co giãn theo lịch (Scheduled Auto-Scaling) cho AI Engine trên ECS Fargate -> **Accepted**

---

## Chi tiết các quyết định kiến trúc

### ADR-001 - Lựa chọn Compute Layer cho AI Engine và Orchestration

- **Status**: Accepted
- **Context**: AI Engine đóng gói mô hình học máy phân tích dữ liệu hóa đơn CUR lớn (có thể lên tới 500MB). Việc chạy mô hình AI đòi hỏi môi trường Docker ổn định, không bị giới hạn thời gian chạy (timeout). Ngược lại, luồng điều phối (Orchestration) chỉ chạy một lần mỗi ngày theo chu kỳ 24 giờ và cần tối ưu chi phí rỗng.
- **Decision**: Sử dụng AWS ECS Fargate làm nền tảng chạy Docker container của AI Engine. Sử dụng AWS Lambda làm công cụ chạy Batch Orchestrator (finops-batch-trigger) và Alert Processor.
- **Consequence**: Đảm bảo AI Engine chạy ổn định mà không lo ngại giới hạn timeout 15 phút của Lambda, đồng thời tận dụng tính chất pay-per-use của Lambda để giảm chi phí Orchestration về $0 khi không có tải.
- **Alternatives considered**: Chạy AI Engine hoàn toàn trên AWS Lambda. Bị loại bỏ do rủi ro timeout 15 phút và giới hạn dung lượng bộ nhớ đệm (ephemeral storage) khi xử lý các tệp tin CUR lịch sử lớn của doanh nghiệp.

---

### ADR-002 - Lựa chọn Database cho Audit Trail và Cache

- **Status**: Accepted
- **Context**: Hệ thống cần lưu giữ nhật ký kiểm toán (Audit Trail) tối thiểu 90 ngày phục vụ SOC2, lưu trữ bộ đệm hoàn tác (rollback-cache), và lưu trữ idempotency cache chống trùng lặp. Tần suất ghi dữ liệu rất thấp (chỉ ghi khi phát hiện bất thường chi phí).
- **Decision**: Sử dụng Amazon DynamoDB ở chế độ On-Demand (Pay-per-request) làm cơ sở dữ liệu duy nhất. Thiết lập mã hóa dữ liệu bằng khóa KMS do khách hàng quản lý và cấu hình tự động dọn dẹp log cũ thông qua tính năng Time To Live (TTL).
- **Consequence**: Loại bỏ hoàn toàn chi phí duy trì cố định hàng tháng (đạt mức $0 nếu không phát sinh request). Đảm bảo tính bảo mật và tuân thủ SOC2 dễ dàng thông qua tính năng tự động xóa dữ liệu sau 90 ngày.
- **Alternatives considered**: Sử dụng Amazon RDS PostgreSQL. Bị loại bỏ do phát sinh chi phí duy trì cố định cao (tối thiểu ~15 USD/tháng cho instance cấu hình thấp nhất) và tốn Ops overhead để bảo trì, sao lưu.

---

### ADR-003 - Thiết kế giao diện ChatOps phê duyệt can thiệp qua Slack

- **Status**: Accepted
- **Context**: CFO yêu cầu kiểm soát chặt chẽ mọi hành động tắt/giảm tài nguyên của hệ thống FinOps để tránh ảnh hưởng đến các hoạt động nghiệp vụ nhạy cảm, đồng thời kỹ sư cần phương thức can thiệp/hoàn tác nhanh chóng mà không cần đăng nhập AWS Console phức tạp.
- **Decision**: Xây dựng luồng phê duyệt và hoàn tác tích hợp trực tiếp qua Slack (Slack ChatOps). Khi phát hiện bất thường, hệ thống gửi tin nhắn Block Kit lên Slack chứa thông tin chi tiết và 2 nút tương tác: Approve (Phê duyệt can thiệp) và Rollback (Hoàn tác can thiệp). Yêu cầu Slack Signature Verification tại API Gateway để chống giả mạo nút bấm.
- **Consequence**: Rút ngắn thời gian phản hồi (RTO) từ vài giờ xuống còn dưới 5 phút, cung cấp trải nghiệm thuận tiện và minh bạch cho kỹ sư phát triển và CFO.
- **Alternatives considered**: Xây dựng Custom Web Portal riêng biệt để kỹ sư đăng nhập phê duyệt. Bị loại bỏ do làm tăng độ phức tạp của dự án, tốn chi phí phát triển và vận hành frontend, quản lý phân quyền người dùng phức tạp.

---

### ADR-004 - Chuyển sang kiến trúc mạng VPC hoàn toàn riêng tư không có NAT Gateway (Zero-NAT)

- **Status**: Accepted
- **Context**: Doanh nghiệp yêu cầu bảo vệ tuyệt đối dữ liệu tài chính (CUR) và thông tin hạ tầng khỏi internet công cộng. Tuy nhiên, NAT Gateway mặc định của AWS tiêu tốn chi phí cố định tối thiểu $32.85/tháng cho mỗi cổng, gây lãng phí lớn khi hệ thống chạy ở quy mô nhỏ hoặc thử nghiệm Sandbox.
- **Decision**: Loại bỏ hoàn toàn Internet Gateway, NAT Gateway và Public Subnets khỏi VPC. Đặt toàn bộ các tài nguyên tính toán (ECS Fargate, Lambda Orchestrator) vào mạng riêng tư (Private Subnets). Thiết lập 8 Interface VPC Endpoints và Gateway Endpoints để kết nối an toàn với các dịch vụ AWS. Đưa Lambda Alert Processor và Lambda Delete Resource ra ngoài VPC (Non-VPC) để gọi Slack Webhook trực tiếp qua internet công cộng hoàn toàn miễn phí.
- **Consequence**: Loại bỏ hoàn toàn chi phí NAT Gateway và giảm thiểu tối đa diện tấn công mạng. Đánh đổi bằng chi phí duy trì cố định cho 8 Interface Endpoints (~$115.20/tháng), tuy nhiên ở quy mô multi-tenant >= 50 tenants, chi phí phân bổ cho mỗi tenant chỉ còn ~$2.30/tháng, tối ưu hơn nhiều so với việc duy trì NAT và phí data transfer qua NAT lớn.
- **Alternatives considered**: Giữ nguyên mạng Public Subnets và sử dụng NAT Gateway. Bị loại bỏ do chi phí cố định cao và tạo thêm diện tấn công logic trực tiếp lên tài nguyên private.

---

### ADR-005 - Áp dụng cơ chế co giãn theo lịch (Scheduled Auto-Scaling) cho AI Engine trên ECS Fargate

- **Status**: Accepted
- **Context**: AI Engine chạy trên ECS Fargate cấu hình 1 vCPU và 2 GB RAM tiêu tốn khoảng $35/tháng nếu duy trì hoạt động 24/7. Trong khi đó, hệ thống vận hành theo chu kỳ Batch 24 giờ và chỉ thực sự phân tích dữ liệu một lần duy nhất trong ngày (khoảng 1 giờ chạy thực tế).
- **Decision**: Cấu hình Application Auto Scaling để điều chỉnh Desired Count của ECS Service `ai-engine` theo lịch trình định sẵn: nâng từ 0 task lên 1 task vào lúc 01:55 UTC (5 phút trước giờ chạy batch) để chuẩn bị tài nguyên, và hạ số lượng task về 0 vào lúc 03:20 UTC sau khi batch hoàn tất chạy truy vấn Athena và Bedrock.
- **Consequence**: Cắt giảm chi phí Fargate Compute rỗng hàng tháng xuống 92.5%, chỉ còn phát sinh ~$2.77/tháng cho toàn bộ hệ thống. Đánh đổi bằng việc AI Engine sẽ ở trạng thái offline ngoài khung giờ chạy batch, do đó các yêu cầu phân tích ad-hoc ngoài khung giờ này sẽ không được đáp ứng tức thời. Hạn chế này được chấp nhận do tính chất batch 24h của hệ thống FinOps.
- **Alternatives considered**: Duy trì ECS Fargate chạy 24/7 với 1 replica. Bị loại bỏ do gây lãng phí chi phí chạy rỗng lớn, vi phạm yêu cầu phi chức năng chi phí < $5.00/tenant/tháng của CFO.
