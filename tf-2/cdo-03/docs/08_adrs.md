# Architecture Decision Records - CDO cdo-03 · Task Force 2 - FinOps Watch

Tài liệu này ghi nhận toàn bộ các quyết định kiến trúc quan trọng (Architecture Decision Records - ADR) được đưa ra bởi nhóm CDO cdo-03 trong quá trình thiết kế và triển khai hệ thống FinOps Watch. Các quyết định này thể hiện tư duy thiết kế, các giải pháp thay thế được cân nhắc và những đánh đổi thực tế nhằm đáp ứng các yêu cầu khắt khe của CFO (Client).

---

## 1. Bản đồ trạng thái quyết định (ADR Status Map)

*   **ADR-001: Chọn kiến trúc Serverless-First cho bộ điều phối và công cụ truy vấn** -> **Status: Accepted**
*   **ADR-002: Chọn Amazon DynamoDB làm kho lưu trữ Audit Trail đạt chuẩn SOC2** -> **Status: Accepted**
*   **ADR-003: Chọn Slack ChatOps và Block Kit làm Approval Gate và giao diện tương tác khẩn cấp** -> **Status: Accepted**

---

## 2. Chi tiết các Quyết định Kiến trúc (ADR Details)

### ADR-001 - Chọn kiến trúc Serverless-First cho bộ điều phối và công cụ truy vấn

- **Status**: Accepted
- **Date**: 2026-06-24
- **Context**: 
  Hệ thống FinOps Watch cần tự động thu thập và phân tích dữ liệu chi phí CUR (Cost and Usage Report) từ S3 định kỳ theo chu kỳ chạy batch (12h/24h/48h) và đưa ra cảnh báo hoặc thực thi ngăn chặn. Hệ thống tự nó phải đáp ứng yêu cầu tối ưu hóa chi phí vận hành cực kỳ nghiêm ngặt của CFO (chi phí vận hành hạ tầng FinOps < $5/tenant/tháng) và giảm thiểu tối đa tải vận hành (Ops overhead) cho đội ngũ DevOps chỉ gồm ít thành viên.

- **Decision**: 
  Quyết định sử dụng kiến trúc **Serverless-First hoàn toàn** cho luồng batch xử lý:
  1. Sử dụng **Amazon EventBridge Cron** để kích hoạt định kỳ.
  2. Sử dụng **AWS Lambda** làm bộ điều phối (Orchestrator) chạy mã nguồn Python thực hiện lấy dữ liệu, gọi API phân tích từ AI Engine, gửi cảnh báo Slack và gọi AWS SDK ngăn chặn.
  3. Sử dụng **Amazon Athena** làm Query Engine truy vấn trực tiếp dữ liệu CUR thô trên Amazon S3 dưới dạng pay-per-query.

- **Consequence**:
  - **Ưu điểm:**
    * Chi phí chạy rỗng (cold standby cost) bằng $0 tuyệt đối. Chỉ phát sinh chi phí khi Lambda chạy (pay-per-use tính theo mili-giây) và khi Athena thực thi quét dữ liệu ($5/TB dữ liệu quét). Với tần suất chạy 24 giờ một lần và lượng dữ liệu demo nhỏ, chi phí ước tính chưa tới $0.1/tháng, đáp ứng xuất sắc chỉ tiêu < $5/tenant/tháng.
    * Không cần quản lý, duy trì hay vá lỗi cho bất kỳ máy chủ ảo nào, giảm thiểu tối đa tải vận hành cho nhóm CDO.
    * Khả năng tự động scale không giới hạn của AWS Lambda và Amazon Athena đảm bảo hệ thống mở rộng mượt mà khi tăng số lượng tài khoản AWS trong Organizations (> 50 tenants).
  - **Đánh đổi:**
    * Giới hạn thời gian chạy (timeout) của AWS Lambda tối đa là 15 phút. Tuy nhiên, do công việc phân tích chi phí định kỳ chỉ chạy trong khoảng vài giây đến dưới 1 phút, giới hạn 15 phút hoàn toàn không ảnh hưởng đến hệ thống.
    * Độ trễ khởi động nguội (cold start) của Lambda: Gây trễ khoảng 1 -> 3 giây cho lượt chạy đầu tiên. Vì đây là tác vụ chạy batch chạy ngầm định kỳ (asynchronous batch job), độ trễ vài giây này hoàn toàn chấp nhận được và không ảnh hưởng đến trải nghiệm người dùng.

- **Alternatives considered**:
  - **Option A (Sử dụng Amazon EKS - Kubernetes làm Compute Layer):** Bị loại bỏ do chi phí cố định để duy trì cụm EKS tối thiểu là rất cao (phí Control Plane là $73/tháng, cộng thêm tối thiểu 2 worker nodes để đảm bảo tính sẵn sàng cao mất khoảng $140/tháng). Mức chi phí cố định > $200/tháng này khiến hệ thống vi phạm trực tiếp yêu cầu tối ưu chi phí của CFO, trong khi CPU phần lớn thời gian sẽ ở trạng thái rỗi (idle). Tải vận hành quản lý cụm, nâng cấp phiên bản K8s cũng quá lớn đối với đội ngũ nhỏ.
  - **Option B (Sử dụng ECS Fargate chạy always-on cho Orchestrator):** Bị loại bỏ vì lãng phí tài nguyên. Bộ điều phối chỉ cần chạy trong vài phút mỗi ngày, việc duy trì một container chạy 24/7 chỉ để đợi trigger từ EventBridge là không tối ưu về mặt tài chính.

---

### ADR-002 - Chọn Amazon DynamoDB làm kho lưu trữ Audit Trail đạt chuẩn SOC2

- **Status**: Accepted
- **Date**: 2026-06-24
- **Context**: 
  Client yêu cầu toàn bộ các hành động ngăn chặn tài nguyên (Containment Actions) như tự động tắt EC2/RDS Sandbox, gắn tag cảnh báo hoặc rollback phải được lưu lại nhật ký kiểm toán (Audit Trail) chi tiết để phục vụ đối soát và tuân thủ các quy tắc bảo mật của tiêu chuẩn SOC2 Type II. Nhật ký này phải lưu trữ tối thiểu 90 ngày, được mã hóa dữ liệu tại chỗ (encryption at rest) và kiểm soát quyền truy cập chặt chẽ. Hệ thống cũng cần kiểm tra tính trùng lặp (idempotency check) dựa trên Idempotency Key trước khi chạy pipeline để tránh chạy trùng một chu kỳ chi phí.

- **Decision**: 
  Sử dụng cơ sở dữ liệu **Amazon DynamoDB (NoSQL)** kết hợp với mã hóa bằng khóa KMS do khách hàng quản lý (Customer Managed Key - CMK) làm kho lưu trữ Audit Trail và quản lý trạng thái chạy của hệ thống.

- **Consequence**:
  - **Ưu điểm:**
    * DynamoDB là dịch vụ Serverless hoàn toàn, hỗ trợ chế độ On-demand (pay-per-request). Với tần suất ghi nhật ký thấp (chỉ ghi khi phát hiện bất thường và thực hiện ngăn chặn), chi phí vận hành gần như bằng $0.
    * Tích hợp sâu và mượt mà với AWS KMS để tự động mã hóa dữ liệu tại chỗ, đáp ứng ngay lập tức yêu cầu bảo mật của chuẩn SOC2.
    * Hỗ trợ tính năng TTL (Time To Live) để tự động xóa các bản ghi cũ hơn 90 ngày mà không cần viết code dọn dẹp hoặc tốn thêm chi phí lưu trữ dư thừa.
    * Tốc độ đọc ghi cực nhanh với độ trễ dưới 10 mili-giây (single-digit millisecond latency), giúp việc kiểm tra Idempotency Key diễn ra tức thì trước khi chạy pipeline.
  - **Đánh đổi:**
    * Cú pháp truy vấn của NoSQL bị giới hạn, không hỗ trợ các lệnh JOIN phức tạp như SQL truyền thống. Tuy nhiên, nhu cầu truy vấn dữ liệu Audit Trail rất đơn giản (chỉ truy vấn theo IdempotencyKey hoặc lọc theo khoảng thời gian timestamp), do đó cấu trúc Key-Value của DynamoDB là quá đủ và tối ưu.

- **Alternatives considered**:
  - **Option A (Sử dụng Amazon RDS PostgreSQL làm Audit Database):** Bị loại bỏ vì RDS yêu cầu chi phí duy trì database instance liên tục 24/7 (tối thiểu khoảng $15 -> $30/tháng cho cấu hình nhỏ nhất có Multi-AZ để đảm bảo HA). Chi phí này quá đắt đỏ và lãng phí cho một tác vụ ghi nhật ký với tần suất rất thấp.
  - **Option B (Ghi trực tiếp log ra Amazon S3 dưới dạng các file JSON thô):** Bị loại bỏ vì S3 không hỗ trợ cơ chế truy vấn nhanh và ghi đè an toàn để thực hiện kiểm tra trùng lặp (idempotency checks) với độ trễ thấp, đồng thời việc hiển thị lịch sử audit log lên QuickSight từ các file S3 thô sẽ phức tạp và chậm hơn rất nhiều so với truy vấn DynamoDB.

---

### ADR-003 - Chọn Slack ChatOps và Block Kit làm Approval Gate và giao diện tương tác khẩn cấp

- **Status**: Accepted
- **Date**: 2026-06-24
- **Context**: 
  Theo quy tắc an toàn (Safe Containment Boundaries), hệ thống FinOps Watch tuyệt đối không được tự động can thiệp vào môi trường Production mà chỉ thực hiện tag cảnh báo hoặc gửi thông báo. Đối với môi trường Sandbox/Dev, các sự cố rõ ràng và có độ tin cậy cao (confidence >= 80%) sẽ được tự động ngăn chặn (Auto-stop), nhưng các sự cố có độ tin cậy thấp (< 80%) hoặc các tài nguyên nhạy cảm vẫn cần có sự phê duyệt của con người trước khi tắt (Approval Gate). Hệ thống cần một giao diện tương tác nhanh, bảo mật và thân thiện với cả kỹ sư lẫn quản lý tài chính để thực hiện phê duyệt khẩn cấp nhằm giảm thiểu tối đa thời gian xử lý sự cố (MTTR).

- **Decision**: 
  Sử dụng giải pháp **Slack ChatOps kết hợp với Slack Block Kit** làm giao diện tương tác và Approval Gate chính thức:
  1. Khi phát hiện bất thường cần phê duyệt, Lambda Orchestrator sẽ gửi một tin nhắn được cấu trúc đẹp mắt bằng Slack Block Kit chứa đầy đủ thông tin (Squad, Service, Cost, Resource ID) kèm các nút bấm tương tác trực quan (Approve / Reject / Rollback).
  2. Sử dụng **AWS Lambda Function URL** (hoặc API Gateway) đóng vai trò là Callback Handler để tiếp nhận và xác thực yêu cầu khi người dùng click vào nút bấm trên Slack, sau đó thực thi hành động tương ứng trên AWS và ghi log lại.

- **Consequence**:
  - **Ưu điểm:**
    * Tận dụng kênh giao tiếp Slack sẵn có của doanh nghiệp. Các kỹ sư và quản lý tài chính có thể phê duyệt hoặc rollback ngay lập tức từ điện thoại di động hoặc máy tính mà không cần phải truy cập vào AWS Console hay bất kỳ trang web quản trị nào khác.
    * Tiết kiệm 100% thời gian thiết kế, lập trình và bảo trì một giao diện Web Frontend riêng biệt (như React/Next.js), giúp nhóm CDO tập trung hoàn thiện hạ tầng cốt lõi trong thời gian 2 tuần ngắn ngủi của Capstone.
    * Tốc độ phản hồi cực kỳ nhanh, giúp giảm thời gian rò rỉ chi phí (cost leak duration) xuống mức tối thiểu.
  - **Đánh đổi:**
    * Phụ thuộc hoàn toàn vào tính sẵn sàng của dịch vụ Slack bên thứ ba. Nếu Slack gặp sự cố sập mạng, quy trình phê duyệt thủ công sẽ bị gián đoạn. Để giảm thiểu rủi ro này, hệ thống sẽ hỗ trợ cơ chế dự phòng: Kỹ sư vẫn có thể đăng nhập vào AWS Console để thực hiện tắt hoặc tag thủ công và hệ thống sẽ tự động đồng bộ trạng thái vào DynamoDB.
    * Đòi hỏi phải cấu hình bảo mật chặt chẽ để xác thực chữ ký của Slack (Slack Signature Verification) trong Callback Handler nhằm ngăn chặn việc giả mạo yêu cầu phê duyệt từ bên ngoài.

- **Alternatives considered**:
  - **Option A (Xây dựng trang Web Portal quản trị riêng bằng React/Next.js host trên CloudFront/S3):** Bị loại bỏ vì thời gian xây dựng quá lâu, đòi hỏi phải thiết lập thêm cơ chế quản lý danh tính, phân quyền đăng nhập (AuthN/AuthZ như Cognito) rất phức tạp, tốn kém tài nguyên và không khả thi trong phạm vi thời gian của dự án.
  - **Option B (Gửi email yêu cầu phê duyệt thông qua AWS SES):** Bị loại bỏ vì email có độ trễ lớn, giao diện tương tác kém trực quan hơn rất nhiều so với tin nhắn Slack và các kỹ sư thường không kiểm tra email liên tục bằng các kênh chat công việc, dẫn đến thời gian rò rỉ chi phí (cost leak) kéo dài.
