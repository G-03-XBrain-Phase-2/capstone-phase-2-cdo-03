# ==============================================================================
# KHO CHỨA CONTAINER ECR (ECR REPOSITORIES)
# ==============================================================================

# 1. ECR Repository cho Fargate AI Engine
resource "aws_ecr_repository" "ai_engine" {
  name                 = "tf2/finops-ai-engine"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "KMS"
    kms_key         = aws_kms_key.finops_key.arn
  }

  tags = {
    Name        = "tf2/finops-ai-engine"
    Description = "Kho chua anh container (registry) cho FinOps Fargate AI Engine"
  }
}

# 2. Lifecycle Policy cho ECR (Chỉ giữ tối đa 10 images gần nhất để tiết kiệm chi phí)
resource "aws_ecr_lifecycle_policy" "ai_engine_policy" {
  repository = aws_ecr_repository.ai_engine.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Chi giu lai 10 anh container gan nhat de toi uu chi phi"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 10
        }
        action = {
          type = "expire"
        }
      }
    ]
  })
}

# 3. Tự động build và push Docker Image lên ECR sau khi tạo Repo
#    - Giúp hạ tầng tự khởi tạo chạy mượt mà ngay từ lần đầu, tránh lỗi ECS tasks bootstrap fail do thiếu image
resource "null_resource" "ecr_image_push" {
  triggers = {
    # Chạy lại nếu Dockerfile hoặc mã nguồn thay đổi
    dockerfile_hash = fileexists("${path.module}/../../../../data/engine-skeleton/Dockerfile") ? filesha256("${path.module}/../../../../data/engine-skeleton/Dockerfile") : "initial"
  }

  provisioner "local-exec" {
    command = <<EOF
      # 1. Đăng nhập Docker vào ECR Registry của tài khoản
      aws ecr get-login-password --region ${var.aws_region} | docker login --username AWS --password-stdin ${var.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com

      # 2. Sử dụng image ổn định có sẵn cục bộ hoặc build mới nếu chưa có
      if docker image inspect tf-2-ai-engine:v1.5.0 >/dev/null 2>&1; then
        echo "Phat hien image on dinh tf-2-ai-engine:v1.5.0 tren may. Dang thuc hien tag..."
        docker tag tf-2-ai-engine:v1.5.0 ${aws_ecr_repository.ai_engine.repository_url}:v1.5.0
      else
        echo "Khong tim thay image cu cuc bo, tien hanh build moi tu ma nguon..."
        docker build -t ${aws_ecr_repository.ai_engine.repository_url}:v1.5.0 ${path.module}/../../../../data/engine-skeleton/
      fi

      # 3. Đẩy Image lên ECR
      docker push ${aws_ecr_repository.ai_engine.repository_url}:v1.5.0
    EOF
  }

  depends_on = [
    aws_ecr_repository.ai_engine
  ]
}

