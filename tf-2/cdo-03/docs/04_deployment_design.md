# Deployment & CI/CD Design - Task Force 2 · CDO cdo-03

Tài liệu này trình bày thiết kế chi tiết quy trình triển khai (Deployment), tích hợp liên tục (CI/CD), và chiến lược quản lý phiên bản hạ tầng dưới dạng mã (IaC GitOps) áp dụng cho hệ thống FinOps Watch của nhóm CDO cdo-03. Thiết kế này được tối ưu hóa cho kiến trúc Serverless-First (AWS Lambda, Amazon Athena, Amazon DynamoDB) và Serverless Container (AWS ECS Fargate) cùng dịch vụ dashboard trực quan hóa chi phí Amazon QuickSight.

---

## 1. IaC Strategy (Chiến lược quản lý hạ tầng bằng mã)

Để đảm bảo tính nhất quán, khả năng tái sử dụng và kiểm soát vết thay đổi hạ tầng, toàn bộ tài nguyên AWS được định nghĩa 100% dưới dạng mã (Infrastructure as Code - IaC).

### 1.1 Lựa chọn công cụ (Tool Choice)

*   **Công cụ IaC chính:** **Terraform (HashiCorp)**.
    *   *Lý do lựa chọn:* Terraform là tiêu chuẩn công nghiệp với khả năng quản lý trạng thái (State) mạnh mẽ, hỗ trợ viết code khai báo (declarative) trực quan, và có cộng đồng hỗ trợ lớn cho AWS. Terraform giúp tách biệt rõ ràng giữa pha lập kế hoạch (Plan) và thực thi (Apply), giảm thiểu rủi ro lỗi hạ tầng.
*   **State Backend:** **Amazon S3 và DynamoDB Lock Table**.
    *   *Lý do lựa chọn:* S3 bucket được cấu hình bảo mật mã hóa và bật Versioning dùng để lưu trữ file trạng thái (`terraform.tfstate`). DynamoDB Table được dùng để thực hiện khóa trạng thái (State Locking), ngăn chặn tình trạng hai kỹ sư cùng thực thi lệnh `terraform apply` một lúc dẫn đến lỗi xung đột và hỏng State.

### 1.2 Cấu trúc thư mục Module IaC (Module Structure)

Thư mục hạ tầng được cấu trúc phân tách rõ ràng để phục vụ việc tái sử dụng và cách ly giữa các môi trường:

```text
infra/
├── modules/
│   ├── networking/        # Khởi tạo VPC, Subnets, Routing, Security Groups, VPC Endpoints
│   ├── compute/           # Cấu hình AWS Lambda và ECS Fargate (AI Engine)
│   ├── data/              # Khởi tạo Amazon DynamoDB (Audit Trail, Rollback Cache, Idempotency Cache, Feature Store) và S3 Telemetry Bucket
│   └── observability/     # Cấu hình CloudWatch Alarms và thiết lập Amazon QuickSight
├── environments/
│   ├── sandbox/           # Root module cấu hình các thông số riêng cho môi trường Sandbox
│   ├── staging/           # Root module cấu hình cho môi trường tích hợp tiền sản xuất
│   └── prod/              # Root module cấu hình cho môi trường Production (Chặn tự động ngăn chặn)
└── README.md
```

### 1.3 Quản lý trạng thái (State Management)

*   **Độc lập theo môi trường:** Mỗi thư mục trong `environments/` sở hữu một file State hoàn toàn riêng biệt trên S3 để tránh việc lỗi của môi trường Sandbox/Staging ảnh hưởng đến môi trường Production.
*   **Cơ chế GitOps cho IaC:** Áp dụng nguyên tắc Git làm nguồn chân lý duy nhất (Git as Single Source of Truth). Mọi thay đổi hạ tầng phải đi qua luồng Pull Request (PR) và được phê duyệt trước khi áp dụng.

---

## 2. Quy trình CI/CD Pipeline (Continuous Integration & Continuous Deployment)

Quy trình CI/CD được tự động hóa hoàn toàn thông qua **GitHub Actions** nhằm đảm bảo mọi dòng code ứng dụng và mã hạ tầng đều được kiểm tra chất lượng chặt chẽ trước khi deploy.

### 2.1 Luồng hoạt động của Pipeline (Pipeline Stages)

Hệ thống triển khai 2 luồng Pipeline riêng biệt cho mã nguồn ứng dụng và mã nguồn hạ tầng:

```text
[Mã nguồn Ứng dụng & Docker Image]
PR Open ──► Build Docker Image ──► Unit/Integration Test ──► Trivy Image Scan ──► Push to ECR ──► ECS Fargate Deploy (Rolling Update)

[Mã nguồn Hạ tầng IaC]
PR Open ──► TFLint & Format Check ──► Terraform Validate ──► Terraform Plan ──► PR Approve ──► Merge ──► Terraform Apply
```

Chi tiết các bước trong quy trình:

| Giai đoạn (Stage) | Công cụ sử dụng | Hoạt động chi tiết | Chất lượng yêu cầu (Quality Gate) |
|---|---|---|---|
| **IaC Lint & Format** | `terraform fmt`, `tflint` | Kiểm tra định dạng code Terraform và quét các lỗi cấu hình bảo mật cơ bản. | 100% code đúng chuẩn, không có lỗi cấu hình nghiêm trọng. |
| **IaC Validation** | `terraform validate` | Kiểm tra tính hợp lệ về mặt cú pháp của code Terraform. | Validate thành công. |
| **Container Pull & Scan** | GitHub Actions Runner & Trivy | Kéo container image chính thức từ registry của nhóm AI (`200000000012.dkr.ecr.ap-southeast-1.amazonaws.com/tf2/finops-ai-engine`) và quét các lỗ hổng bảo mật. | 0 lỗ hổng CRITICAL, tối đa 3 lỗ hổng HIGH. |
| **IaC Planning** | `terraform plan` | Tạo bản xem trước (Preview) các tài nguyên sẽ bị thêm, sửa, xóa trên AWS. | Kỹ sư DevOps duyệt thủ công kết quả plan trên PR. |
| **Push to Registry** | AWS ECR | Đăng nhập và push Docker image đã qua kiểm tra lên AWS ECR nội bộ của CDO Platform bằng quyền assume-role OIDC. | Push thành công, gắn tag theo Git Commit SHA. |
| **Deploy App/Infra** | Terraform & ECS Deploy | Thực thi `terraform apply` tạo hạ tầng và cập nhật định nghĩa tác vụ (Task Definition) trên ECS Fargate. | Thực thi thành công 100%. |
| **Smoke Test** | Custom Python Script | Gửi request test nhanh tới Lambda Orchestrator và Fargate API để kiểm tra kết nối. | HTTP Status Code trả về 200 OK. |

### 2.2 Chiến lược phân nhánh Git (Branching Strategy)

*   `feature/*`: Nhánh phát triển tính năng của từng thành viên. Tạo PR trỏ vào `develop`.
*   `develop`: Nhánh tích hợp. Tự động deploy lên môi trường Staging mỗi khi có commit.
*   `main`: Nhánh chạy chính thức trên Production. Chỉ cho phép merge thông qua Pull Request từ `develop` và yêu cầu tối thiểu 1 kỹ sư DevOps phê duyệt (Approve) thủ công.

---

## 3. Quản lý cấu hình dạng mã (GitOps & Continuous Delivery)

Do hệ thống được xây dựng trên kiến trúc Serverless-First (AWS Lambda) và Serverless Container (ECS Fargate) thay vì sử dụng Kubernetes (EKS), chúng tôi **không sử dụng** các công cụ GitOps truyền thống cho K8s như ArgoCD hay Flux.

Thay vào đó, nguyên lý GitOps được áp dụng cho hạ tầng thông qua **GitHub Actions Terraform Workflow**:

### 3.1 Cơ chế đồng bộ hạ tầng (IaC GitOps)
*   **Tránh lệch cấu hình (Drift Detection):** Thiết lập một cron job hàng ngày trên GitHub Actions tự động chạy lệnh `terraform plan -detailed-exitcode`. Nếu phát hiện có sự thay đổi cấu hình hạ tầng thực hiện bằng tay trực tiếp trên AWS Console (Drift), hệ thống sẽ ngay lập tức gửi thông báo khẩn cấp tới kênh Slack `#ops-alerts` kèm theo chi tiết tài nguyên bị sửa đổi để DevOps thực hiện đồng bộ lại vào code.
*   **Chặn thay đổi phá hủy (Destructive Changes Gate):** Cấu hình pipeline để phát hiện các hành động có nguy cơ gây mất dữ liệu (ví dụ: Terraform muốn recreate hoặc delete DynamoDB table hay S3 bucket). Các thay đổi này bắt buộc phải yêu cầu xác nhận thủ công (Manual Gate Approval) từ Admin.

---

## 4. Chiến lược triển khai ứng dụng (Deployment Strategy)

Để giảm thiểu thời gian gián đoạn hệ thống (downtime) và rủi ro khi cập nhật phiên bản mới của AI Engine và Orchestrator, các chiến lược triển khai an toàn được áp dụng:

### 4.1 Triển khai AI Engine trên ECS Fargate (ECS Rolling Update)
*   **Phương thức:** Sử dụng chiến lược **Rolling Replacement (Cập nhật cuốn chiếu)** mặc định của AWS ECS.
*   **Cấu hình tham số:**
    *   `minimum_healthy_percent = 100`: Đảm bảo luôn duy trì tối thiểu 100% số lượng container cũ hoạt động bình thường trong quá trình deploy để phục vụ các yêu cầu phân tích chi phí.
    *   `maximum_percent = 200`: Cho phép ECS tạo thêm tối đa gấp đôi số lượng container mới chạy song song trong khi thực hiện kiểm tra sức khỏe (Health Check). Sau khi container mới vượt qua health check thành công, ECS mới thực hiện chuyển tiếp traffic và tắt container cũ.

### 4.2 Triển khai Lambda Orchestrator (Canary Deployment)
*   **Phương thức:** Sử dụng **AWS CodeDeploy** kết hợp với Lambda Aliases.
*   **Chiến lược điều phối traffic:** Áp dụng quy tắc `Canary10Percent5Minutes`. Khi deploy code Lambda mới, CodeDeploy sẽ chuyển **10%** lưu lượng chạy thử sang code mới. Sau 5 phút, nếu CloudWatch Alarms không ghi nhận bất kỳ lỗi ứng dụng nào (Error Rate = 0%), CodeDeploy sẽ tự động chuyển nốt **90%** traffic còn lại sang phiên bản mới. Nếu xuất hiện bất kỳ lỗi nào, hệ thống lập tức tự động Rollback về phiên bản cũ dưới 60 giây.

### 4.3 Triển khai và liên kết Amazon QuickSight
*   Để tối ưu hóa thời gian triển khai, giảm thiểu tải vận hành và chi phí hạ tầng (sử dụng dịch vụ BI serverless hoàn toàn không cần tự quản trị máy chủ hay cơ sở dữ liệu phụ trợ):
    *   **Cách triển khai:** Các tài nguyên của **Amazon QuickSight** (Data Source, Dataset, Analysis, Dashboard) được định nghĩa và quản lý dưới dạng mã thông qua Terraform (sử dụng các tài nguyên `aws_quicksight_data_source`, `aws_quicksight_dataset`, `aws_quicksight_analysis`, và `aws_quicksight_dashboard`).
    *   **Định danh người dùng:** Tích hợp với **AWS IAM** và **AWS IAM Identity Center** (hoặc Active Directory / SAML) để thực hiện liên kết định danh (identity federation), cấp quyền truy cập theo vai trò (Role-based Access Control - RBAC) cho người dùng thuộc bộ phận tài chính (Finance - Reader) và quản trị viên (Admin/Author).
    *   **Đấu nối dữ liệu:** Amazon QuickSight cấu hình IAM Role để kết nối và truy vấn trực tiếp dữ liệu thông qua **Amazon Athena** (để quét dữ liệu hóa đơn CUR lưu trữ trên S3 thông qua Glue Data Catalog) và kết nối với **Amazon DynamoDB** (thông qua Athena Federated Query hoặc pipeline Glue sang S3) để trực quan hóa lịch sử kiểm toán (Audit Trail). Toàn bộ luồng kết nối dữ liệu được mã hóa bảo mật (SSL/TLS) và thực thi trong môi trường nội bộ AWS, không đi qua Internet công cộng.
    *   **Giao diện thân thiện với bộ phận Tài chính (Finance-Friendly Dashboard):** Dashboard được thiết kế trực quan, loại bỏ các thông tin kỹ thuật thô phức tạp (technical logs dump) để phục vụ trực tiếp cho CFO và bộ phận Tài chính. Người dùng có thể theo dõi biến động chi phí, lọc theo từng Squad/Account, xem danh sách tài nguyên rỗi, và đánh giá hiệu quả tiết kiệm thực tế mà không cần viết các truy vấn SQL hay DynamoDB phức tạp. Các biểu đồ chính bao gồm: Xu hướng chi tiêu hàng ngày, Thống kê lãng phí theo từng đội phát triển (Idle cost by squad), và Báo cáo tổng chi phí được bảo vệ/tiết kiệm (Cost saved metrics).

---

## 5. Phân tách môi trường (Environment Separation)

Chúng tôi phân tách hoàn toàn 3 môi trường:

| Tên môi trường | Mục đích sử dụng | AWS Account sử dụng | Tự động triển khai (Auto-deploy) |
|---|---|---|---|
| **Sandbox** | Thử nghiệm, huấn luyện AI, kiểm thử hạ tầng mới của DevOps. | `Sandbox-Account` | Tự động deploy mỗi khi có commit/PR trên nhánh `feature/*`. |
| **Staging** | Tích hợp E2E giữa AI Engine thật và Platform trước khi lên sản xuất. | `Staging-Account` | Tự động deploy khi PR được merge vào nhánh `develop`. |
| **Production** | Giám sát chi phí thật của công ty. Tuyệt đối chặn các hành vi tự động stop tài nguyên. | `Production-Account` | Merge vào nhánh `main`. Yêu cầu chạy phê duyệt thủ công (Terraform Apply Gate) sau khi kiểm tra Plan thành công. |

### 5.1 Cơ chế khóa ngân sách lỗi (Error Budget Lock - Trạng thái LOCKED)

Khi hệ thống AI Engine gửi phản hồi có trạng thái `LOCKED` (do tenant vượt quá ngân sách lỗi cho phép - Error Budget):
*   **Nguyên tắc an toàn:** Tuyệt đối không tự động thay đổi IAM Policy hoặc Permission Boundary ở runtime (tránh rủi ro lỗi cấu hình bảo mật và vi phạm quy tắc cứng của Capstone).
*   **Cơ chế hoạt động:** CDO Platform thực hiện tự động chặn việc gọi thực thi lệnh can thiệp (Safe Containment) thông qua **kiểm tra logic ở mức code ứng dụng (logical checks ở mức application code)** bên trong Lambda Delete Resource. Khi nhận được yêu cầu can thiệp từ Slack, Lambda sẽ kiểm tra trạng thái khóa của tenant từ DynamoDB. Nếu trạng thái là `LOCKED`, Lambda sẽ từ chối gọi API AWS (`boto3`) để dừng tài nguyên thực tế và tự động chuyển sang chế độ chỉ ghi nhận thông tin mô phỏng (Dry-Run Mode) với kết quả `DRY_RUN_SUCCESS`.

---

## 6. Quản lý thông tin mật trong Pipeline (Secrets in Pipeline)
*   **Không lưu trữ khóa tĩnh:** Pipeline CI/CD trên GitHub Actions kết nối với AWS thông qua cơ chế **OIDC (OpenID Connect)**. GitHub sẽ assume một IAM Role tạm thời có thời hạn ngắn (Short-lived session) để thực hiện deploy, loại bỏ việc lưu trữ AWS Access Key/Secret Key tĩnh trên GitHub.
*   **Quét rò rỉ (Secrets Scanning):** Tích hợp công cụ `gitleaks` quét lịch sử commit PR để phát hiện và ngăn chặn việc vô tình đẩy khóa bảo mật hoặc token Slack lên repo.

---

## 7. Quy trình tự động phân bổ tài nguyên cho Squad mới (Tenant Onboarding)

Để đáp ứng yêu cầu tự động onboarding một Squad mới trong dưới 30 phút mà không cần can thiệp thủ công:

```text
1. API gọi yêu cầu Onboard: POST /tenants (Tham số: squad_name, email_lead)
2. AWS Step Functions được kích hoạt để chạy luồng tự động:
   * Bước 2.1: Gọi Terraform script để tạo phân vùng lưu trữ CUR riêng tư trên S3.
   * Bước 2.2: Khởi tạo phân quyền IAM Role riêng cho Squad mới.
   * Bước 2.3: Tạo record thông tin cấu hình của Squad vào DynamoDB.
3. Hệ thống chạy Smoke Test tự động để xác nhận kết nối mạng và phân quyền.
4. Gửi Webhook callback báo trạng thái thành công và gửi thông tin cấu hình về Slack của Squad Lead.
```
*Thời gian thực hiện toàn bộ luồng tự động onboarding dự kiến chưa đầy **5 phút**, vượt xa chỉ tiêu tối đa 30 phút của CFO.*

---

## Related documents (Tài liệu liên quan)

*   [02_infra_design.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/02_infra_design.md) - Tài liệu thiết kế kiến trúc hạ tầng chi tiết.
*   [03_security_design.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/03_security_design.md) - Thiết kế bảo mật kiểm soát quyền hạn IAM và Secrets.
*   [08_adrs.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/08_adrs.md) - Các quyết định kiến trúc cốt lõi làm cơ sở cho thiết kế này.
