# Hướng Dẫn Thiết Lập Các Thành Phần Thủ Công (Manual Setup Guide)

Tài liệu này hướng dẫn cách cấu hình và triển khai các tài nguyên hạ tầng của **FinOps Watch (CDO-03)** không thể tự động hóa hoàn toàn bằng Terraform hoặc yêu cầu can thiệp thủ công bên ngoài AWS Hub account.

---

## 1. Yêu cầu Quyền truy cập các Mô hình Amazon Bedrock (Hub Account)

Amazon Bedrock yêu cầu bạn phải kích hoạt quyền sử dụng mô hình (Model Access) trước khi ứng dụng có thể gửi request. Việc này chỉ có thể làm thủ công qua AWS Console.

### Các bước thực hiện:
1. Đăng nhập vào **AWS Management Console** của Hub Account (`493499579600`).
2. Chuyển sang Region **Singapore (`ap-southeast-1`)** (hoặc Region nơi bạn deploy ECS task).
3. Tìm kiếm dịch vụ **Amazon Bedrock**.
4. Ở thanh điều hướng bên trái, cuộn xuống và chọn **Model access**.
5. Bấm nút **Manage model access** ở góc phải.
6. Chọn các mô hình sau (cần cho tính năng quyết định can thiệp & RCA):
   - **Amazon Titan** (Titan Text G1 - Lite hoặc Express)
   - **Anthropic Claude** (Claude 3 Haiku hoặc Claude 3.5 Sonnet nếu có sẵn)
7. Cuộn xuống và bấm **Save changes**. Trạng thái sẽ chuyển từ `Available to request` sang `Access granted` (có thể mất vài phút).

---

## 2. Thiết lập Webhook của Ứng dụng Slack (Kênh Engineer & Finance)

Hệ thống gửi cảnh báo thông qua các Slack Webhooks bảo mật.

### Các bước thực hiện:
1. Truy cập [Slack API: Applications](https://api.slack.com/apps) và đăng nhập vào Slack Workspace của bạn.
2. Bấm **Create New App** -> Chọn **From scratch**.
3. Đặt tên ứng dụng (ví dụ: `FinOps Watch Bot`) và chọn Workspace của bạn.
4. Sau khi tạo App, chọn **Incoming Webhooks** từ menu bên trái.
5. Bật nút **Activate Incoming Webhooks** sang `On`.
6. Cuộn xuống và bấm **Add New Webhook to Workspace**:
   - Lần 1: Chọn kênh kỹ thuật (ví dụ: `#finops-alert-dev`) -> Lưu lại Webhook URL dành cho **Engineer**.
   - Lần 2: Chọn kênh tài chính (ví dụ: `#finops-alert-finance`) -> Lưu lại Webhook URL dành cho **Finance**.
7. Lưu trữ các webhook này an toàn để chuẩn bị nạp vào AWS Secrets Manager ở bước tiếp theo.

---

## 3. Cập nhật Giá trị Thật cho AWS Secrets Manager

Mã nguồn Terraform tạo Secret `finops-watch/sandbox/slack-webhook` với các giá trị placeholder. Bạn cần cập nhật các Webhook URL thật của Slack vào Secret này.

### Cách 1: Sử dụng AWS CLI (Khuyên dùng)
Chạy lệnh sau trên terminal của bạn (thay thế webhook thật của bạn vào):
```bash
aws secretsmanager put-secret-value \
  --secret-id finops-watch/sandbox/slack-webhook \
  --secret-string '{"SLACK_WEBHOOK_ENGINEER":"https://hooks.slack.com/services/YOUR_WORKSPACE/YOUR_RECEIVER/YOUR_TOKEN_1","SLACK_WEBHOOK_FINANCE":"https://hooks.slack.com/services/YOUR_WORKSPACE/YOUR_RECEIVER/YOUR_TOKEN_2"}' \
  --region ap-southeast-1
```

### Cách 2: Sử dụng AWS Console
1. Truy cập dịch vụ **Secrets Manager** trên console.
2. Chọn secret `finops-watch/sandbox/slack-webhook`.
3. Trong phần **Secret value**, bấm **Retrieve secret value** -> chọn **Edit**.
4. Cập nhật các khóa `SLACK_WEBHOOK_ENGINEER` và `SLACK_WEBHOOK_FINANCE` bằng webhook thật của bạn.
5. Bấm **Save**.

---

## 4. Cấu hình Mượn Quyền Liên Tài Khoản (Spoke Account B - `945125812908`)

Để Lambda Hub có thể tự động dừng EC2 nhàn rỗi ở tài khoản Spoke, bạn phải thiết lập IAM Role tương ứng bên tài khoản Spoke.

### Các bước thực hiện trên tài khoản Spoke B (`945125812908`):

1. Đăng nhập vào AWS Console của **Spoke Account**.
2. Truy cập dịch vụ **IAM** -> chọn **Roles** -> bấm **Create role**.
3. Chọn loại Trusted Entity: **Custom trust policy**.
4. Gán Trust Policy sau để chỉ cho phép Lambda execution role của Hub account (`493499579600`) thực hiện AssumeRole và TagSession (ABAC):
   ```json
   {
       "Version": "2012-10-17",
       "Statement": [
           {
               "Effect": "Allow",
               "Principal": {
                   "AWS": [
                       "arn:aws:iam::493499579600:role/service-role/containment-executor-role-z8ewcnap",
                       "arn:aws:iam::493499579600:role/service-role/batch-orchestrator-role-fkek6qbm",
                       "arn:aws:iam::493499579600:role/batch-orchestrator-role-tf"
                   ]
               },
               "Action": [
                   "sts:AssumeRole",
                   "sts:TagSession"
               ]
           }
       ]
   }
   ```
5. Đặt tên Role là **`finops-remediation-role`**.
6. Gán các quyền sau bằng cách tạo một **Inline Policy** gán vào Role này:
   ```json
   {
       "Version": "2012-10-17",
       "Statement": [
           {
               "Sid": "EC2ContainmentActions",
               "Effect": "Allow",
               "Action": [
                   "ec2:CreateTags",
                   "ec2:DeleteTags",
                   "ec2:StopInstances",
                   "ec2:StartInstances",
                   "ec2:DescribeInstances",
                   "ec2:DescribeTags"
               ],
               "Resource": "*"
           }
       ]
   }
   ```
7. Bấm **Create role**.

---

## 5. Khởi tạo Phân vùng Athena và Glue Crawler chạy lần đầu

Athena yêu cầu bạn phải tạo phân vùng (partitions) hoặc nạp siêu dữ liệu (metadata) của dữ liệu thô CUR từ S3 để có thể thực hiện câu truy vấn `SELECT` thành công.

### Các bước thực hiện:
1. Đảm bảo bạn đã upload tệp tin CUR dạng `.csv` hoặc `.json.gz` lên S3 Bucket theo đúng cấu trúc:
   `s3://company-cdo-493499579600-telemetry/cur-raw/`
2. Đăng nhập vào AWS Console của Hub account -> Chọn dịch vụ **Athena**.
3. Chọn Workgroup: **`finops-workgroup`** từ thanh thả xuống.
4. Thực hiện câu lệnh sau để tự động tải các dữ liệu phân vùng mới nếu bạn phân chia cấu trúc thư mục (ví dụ `/year=2026/month=07/`):
   ```sql
   MSCK REPAIR TABLE finops_db.cur_raw_three_months;
   ```
5. Nếu bạn không sử dụng phân vùng thư mục động mà nạp thẳng dữ liệu vào thư mục gốc S3 location, Athena sẽ tự động tìm thấy các dòng dữ liệu ngay khi bạn chạy truy vấn.

---

## 6. Amazon QuickSight Dashboard (Finance Dashboard)

Thiết lập trực quan hóa chi phí lãng phí không thể tự động hóa qua Terraform do tính chất giao diện người dùng kéo-thả của QuickSight.

### Các bước thực hiện:
1. Đăng ký tài khoản **Amazon QuickSight** (nếu chưa có).
2. Tạo một **Data Source** trỏ đến **Amazon Athena**:
   - Database: `finops_db`
   - Table: `cur_raw_three_months` hoặc sử dụng View do Athena cung cấp.
3. Tạo **Dataset** và cấu hình lịch làm mới (Schedule refresh) hàng ngày sau khi batch hoàn tất (ví dụ: 04:00 UTC).
4. Thiết kế các biểu đồ (Visuals) trên Dashboard:
   - Tổng chi phí lãng phí theo ngày/tuần (`unblended_cost`).
   - Danh sách các tài nguyên nhàn rỗi (`resource_id` có `usage_density_24h` < 0.05).
   - Tỷ lệ chi phí tối ưu hóa thành công.
5. Bấm **Publish Dashboard** và chia sẻ quyền xem (Viewer) cho đội ngũ Finance/CFO.
