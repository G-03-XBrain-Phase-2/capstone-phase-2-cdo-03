# Cost Analysis - Task Force 2 · CDO cdo-03

Tài liệu này phân tích chi tiết mô hình tài chính (Cost Model), dự báo chi phí vận hành ở các quy mô khác nhau, và chứng minh tính hiệu quả vượt trội về mặt tài chính của giải pháp Serverless-First do nhóm CDO cdo-03 lựa chọn. Mục tiêu tối cao là đáp ứng yêu cầu của CFO về việc tối ưu chi phí vận hành hệ thống FinOps Watch (Cost per tenant/month < $5).

---

## 1. Mô hình chi phí trên mỗi Tenant (Cost Model per Tenant - Dự báo)

Chúng tôi tính toán chi phí trung bình hàng tháng cho một Tenant (tương đương với một Squad hoặc một tài khoản AWS trong Organization). Mô hình dưới đây giả định hệ thống đang phục vụ quy mô cơ sở là **50 tenants** hoạt động đồng thời.

| Thành phần hạ tầng | Dịch vụ AWS sử dụng | Đơn giá chi tiết (AWS Pricing) | Tải tiêu thụ trung bình/Tenant/Tháng | Chi phí/Tenant/Tháng |
|---|---|---|---|---|
| **Compute (Orchestrator)** | AWS Lambda | $0.20/1 triệu yêu cầu & $0.0000166667/GB-giây. | * Tần suất chạy: 24 giờ một lần (30 lần/tháng).<br>* Thời gian xử lý: 10 giây/lần với cấu hình 1024MB RAM (300 GB-giây). | **$0.005 / tenant / tháng** (Gần như bằng 0) |
| **Compute (AI Engine)** | AWS ECS Fargate | * $0.04048/vCPU-giờ.<br>* $0.004445/GB-giờ.<br>(Cấu hình 1 task shared: 0.25 vCPU, 0.5 GB RAM = ~$8.20/tháng). | Chia sẻ tài nguyên (Shared Pool) giữa 50 tenants. | **$0.164 / tenant / tháng** |
| **Database (Audit Log)** | Amazon DynamoDB | * $1.25/1 triệu lần ghi (WCU).<br>* $0.25/1 triệu lần đọc (RCU).<br>* $0.25/GB/tháng. | * 5 bản ghi audit/tháng cho các sự cố.<br>* Dung lượng lưu trữ < 1 MB. | **$0.001 / tenant / tháng** |
| **Query Engine** | Amazon Athena | $5.00 / 1 TB dữ liệu quét (data scanned). | * Dữ liệu CUR mỗi ngày là 10 MB.<br>* Chạy query 30 lần/tháng quét tổng cộng 300 MB. | **$0.0015 / tenant / tháng** |
| **Storage (Billing Data)** | Amazon S3 | $0.023 / GB/tháng (S3 Standard). | 300 MB dữ liệu CUR tích lũy. | **$0.0069 / tenant / tháng** |
| **Data Transfer (Mạng)** | NAT Gateway & VPC Endpoints | * $0.045 / giờ chạy NAT.<br>* $0.045 / GB truyền qua NAT.<br>(NAT Gateway cố định: ~$32.85/tháng). | * Tránh NAT nhờ VPC Endpoints cho S3/KMS.<br>* NAT Gateway chia sẻ giữa 50 tenants. | **$0.657 / tenant / tháng** (Chi phí cố định phân bổ) |
| **AI Inference** | AWS Bedrock (Claude 3.5 Sonnet) | * Input: $3.00 / 1 triệu tokens.<br>* Output: $15.00 / 1 triệu tokens. | 5 cuộc gọi AI/tháng. Mỗi cuộc gọi tiêu thụ 2000 input tokens và 500 output tokens. | **$0.0675 / tenant / tháng** |
| **Tổng cộng chi phí** | | | | **$0.903 / tenant / tháng** |

*Kết quả phân tích dự báo cho thấy chi phí vận hành thực tế chỉ ở mức **~$0.90 / tenant / tháng**, đạt hiệu quả tối ưu vượt trội và nằm sâu dưới giới hạn trần $5.00 của CFO.*

---

## 2. Chi phí khi mở rộng quy mô (Cost at Scale)

Bảng dưới đây dự báo tổng chi phí hàng tháng của toàn bộ hệ thống và chi phí trung bình trên mỗi tenant khi số lượng tenant tăng dần. Điều này chứng minh hiệu ứng kinh tế theo quy mô (economies of scale) nhờ việc phân bổ chi phí cố định (như NAT Gateway và Fargate base task):

| Số lượng Tenant | Chi phí cố định hàng tháng (NAT + ECS Fargate) | Chi phí biến đổi hàng tháng (Lambda + Bedrock + S3 + Athena) | Tổng chi phí hệ thống/Tháng | Chi phí trung bình/Tenant/Tháng |
|---|---|---|---|---|
| **10 tenants** | $41.05 | $0.90 | $41.95 | **$4.20 / tenant / tháng** |
| **50 tenants** | $41.05 | $4.50 | $45.55 | **$0.91 / tenant / tháng** |
| **200 tenants** | $49.25 (Scale ECS lên 2 tasks để chịu tải) | $18.00 | $67.25 | **$0.34 / tenant / tháng** |

*Nhận xét: Khi số lượng tenant tăng lên 200, chi phí trung bình trên mỗi tenant giảm mạnh xuống chỉ còn $0.34/tháng (giảm 12.3 lần so với quy mô 10 tenants). Điều này chứng minh kiến trúc Serverless-First kết hợp với Fargate Shared Pool có khả năng tối ưu hóa chi phí cực tốt khi quy mô doanh nghiệp mở rộng.*

---

## 3. Các biện pháp tối ưu hóa chi phí được áp dụng (Cost Optimization Applied)

Chúng tôi thiết kế hệ thống tuân thủ nghiêm ngặt các nguyên tắc tối ưu hóa chi phí của AWS Well-Architected Framework:

1.  **Tránh NAT Gateway bằng VPC Endpoints:** 
    Thiết lập S3 Gateway Endpoint hoàn toàn miễn phí để chuyển lưu lượng truy cập tệp CUR khổng lồ nội bộ trong mạng AWS. Quyết định này giúp tiết kiệm hàng chục USD tiền truyền dữ liệu (Data Transfer) qua NAT mỗi tháng.
2.  **Sử dụng DynamoDB On-Demand Mode:**
    Thay vì cấu hình Provisioned Capacity (phải trả tiền cố định hàng giờ cho năng lực đọc/ghi), chúng tôi chọn chế độ On-demand. Hệ thống chỉ phải trả tiền cho số lượng bản ghi audit thực tế ghi xuống, giúp chi phí lưu trữ gần như bằng 0 trong giai đoạn không xảy ra sự cố.
3.  **Athena Partitioning (Phân vùng dữ liệu):**
    Thiết lập AWS Glue Crawler tự động phân vùng dữ liệu CUR theo các cột `year` và `month`. Các câu lệnh SQL truy vấn chi phí hàng ngày chỉ quét qua phân vùng của tháng hiện tại thay vì quét toàn bộ dữ liệu lịch sử nhiều năm, giúp giảm 90% chi phí Athena Data Scanned.
4.  **Thiết lập S3 Lifecycle Rules:**
    Cấu hình vòng đời tệp trên S3 tự động chuyển các kết quả truy vấn Athena tạm thời sang dạng hết hạn (Expired) và xóa sau 7 ngày để tránh tích tụ rác lưu trữ.

---

## 4. So sánh chi phí với các nhóm cùng Task Force (Cost vs Alternatives)

Hai nhóm CDO đối thủ trong cùng Task Force 2 sử dụng các hướng đi công nghệ khác nhau. Dưới đây là phân tích so sánh chi phí dự báo để làm nổi bật lợi thế cạnh tranh của nhóm cdo-03:

| Góc tiếp cận công nghệ | Chi phí dự báo/Tenant/Tháng (Quy mô 50 tenants) | Lý do và đánh đổi về mặt tài chính |
|---|---|---|
| **nhóm cdo-03 (Serverless-First: Lambda + Athena)** | **$0.91** | * Ưu điểm: Chi phí chạy rỗng gần như bằng 0. Tự động scale mượt mà.<br>* Đánh đổi: Có độ trễ khởi động nguội (cold start) nhỏ nhưng không đáng kể đối với tác vụ chạy batch. |
| **Nhóm đối thủ A (Kubernetes-Heavy: Amazon EKS)** | **$4.91** | * Lý do đắt đỏ: Bắt buộc phải duy trì cụm EKS Control Plane ($73/tháng) và tối thiểu 2 EC2 Instances làm worker nodes (tốn ~$140/tháng) chạy 24/7 để đảm bảo High Availability.<br>* Đánh đổi: Chi phí cố định quá cao. Hệ thống chạy lãng phí khi CPU rỗi. |
| **Nhóm đối thủ B (Always-on ECS Fargate Service)** | **$2.50** | * Lý do đắt đỏ: Duy trì nhiều container chạy continuous cho cả luồng orchestrator và AI Engine, không tối ưu hóa theo chu kỳ xử lý dạng batch.<br>* Đánh đổi: Thời gian phản hồi API nhanh hơn một chút nhưng chi phí cố định hàng tháng gấp 2.7 lần nhóm cdo-03. |

---

## 5. Số liệu thực tế đo lường (Measured Actual - Sẽ điền ở Tuần 12)

*Mục này sẽ được cập nhật số liệu thực tế đo lường được trên tài khoản AWS Sandbox sau 2 tuần chạy thử nghiệm ở Tuần 12.*

### 5.1 Chi phí tiêu hao trong 2 tuần Capstone
*(Sẽ cập nhật bảng số liệu thực tế từ AWS Billing Dashboard)*

### 5.2 Chi phí thực tế trên mỗi Tenant mẫu
*(Sẽ đo lường lượng CPU/RAM và số lượng AI tokens tiêu thụ thực tế của 3 tenant thử nghiệm để quy đổi)*

---

## 6. Các chốt chặn chi phí (Cost Guardrails)

Để hệ thống FinOps Watch tự nó không trở thành một tác nhân gây phát sinh chi phí ngoài kiểm soát (runaway cost), chúng tôi thiết lập các chốt chặn sau:

1.  **AWS Billing Budget Alert:**
    Cấu hình AWS Budget gửi cảnh báo qua Email/Slack khi tổng chi phí hạ tầng của FinOps Watch vượt quá **70%**, **90%** và **100%** ngân sách thử nghiệm ($200/tháng).
2.  **Giới hạn số lượng tokens Bedrock (Token Cap):**
    Thiết lập tham số `max_tokens` trong các cuộc gọi API Bedrock và cấu hình CloudWatch Metric Filter để phát hiện và tự động ngắt kết nối nếu phát hiện AI Engine bị lặp vòng lặp vô hạn (infinite loop) gọi Bedrock liên tục.

---

## 7. Đề xuất tối ưu hóa chi phí khi lên Production (Production Recommendations)

Khi doanh nghiệp đưa giải pháp FinOps Watch này lên môi trường Production thật phục vụ lâu dài, chúng tôi khuyến nghị áp dụng:

1.  **Mua Compute Savings Plans:**
    Cam kết sử dụng AWS Compute trong 1 hoặc 3 năm để giảm tới **66%** chi phí chạy ECS Fargate cho AI Engine.
2.  **DynamoDB Reserved Capacity:**
    Nếu quy mô doanh nghiệp lớn (> 500 tenants) phát sinh lượng ghi log audit liên tục, chuyển DynamoDB sang chế độ Provisioned Capacity và mua trước dung lượng cam kết để tiết kiệm **53%** chi phí so với chế độ On-demand.

---

## Related documents (Tài liệu liên quan)

*   [02_infra_design.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/02_infra_design.md) - Thiết kế hạ tầng vật lý quyết định mô hình chi phí này.
*   [08_adrs.md](file:///Users/enma/Downloads/Coding/Cloud_Engineer/Unitled/capstone-p/capstone/tf-2/cdo-03/docs/08_adrs.md) - Ghi nhận quyết định kiến trúc chọn Serverless để tối ưu chi phí (ADR-001 và ADR-002).
