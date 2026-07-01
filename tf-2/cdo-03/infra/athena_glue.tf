# ==============================================================================
# CÁC TÀI NGUYÊN ATHENA VÀ GLUE DATA CATALOG
# ==============================================================================

# 1. Glue Database cho FinOps Watch
resource "aws_glue_catalog_database" "finops_db" {
  name        = "finops_db"
  description = "Co so du lieu Glue Catalog cho cac duong truyen truy van Athena cua FinOps"
}

# 2. Bảng ngoài (External Table) mô tả schema CUR raw logs lưu trữ tại S3
#    - Dựa trên schema định nghĩa cho dữ liệu hóa đơn 3 tháng
resource "aws_glue_catalog_table" "cur_raw_table" {
  name          = "cur_raw"
  database_name = aws_glue_catalog_database.finops_db.name
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "classification"         = "csv"
    "skip.header.line.count" = "1"
    "typeOfData"             = "file"
  }

  storage_descriptor {
    location      = "s3://${aws_s3_bucket.telemetry.bucket}/cur-raw/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      name                  = "csv-serde"
      serialization_library = "org.apache.hadoop.hive.serde2.OpenCSVSerde"
      parameters = {
        "separatorChar" = ","
        "quoteChar"     = "\""
        "escapeChar"    = "\\"
      }
    }

    columns {
      name = "line_item_usage_start_date"
      type = "string"
    }

    columns {
      name = "line_item_usage_account_id"
      type = "string"
    }

    columns {
      name = "line_item_product_code"
      type = "string"
    }

    columns {
      name = "line_item_usage_type"
      type = "string"
    }

    columns {
      name = "line_item_operation"
      type = "string"
    }

    columns {
      name = "line_item_resource_id"
      type = "string"
    }

    columns {
      name = "line_item_usage_amount"
      type = "double"
    }

    columns {
      name = "pricing_unit"
      type = "string"
    }

    columns {
      name = "line_item_unblended_cost"
      type = "double"
    }

    columns {
      name = "resource_tags_user_environment"
      type = "string"
    }

    columns {
      name = "resource_tags_user_team"
      type = "string"
    }

    columns {
      name = "resource_tags_user_owner"
      type = "string"
    }
  }
}

# 3. Athena Workgroup chuyên dụng cho FinOps queries
resource "aws_athena_workgroup" "finops" {
  name        = "finops-workgroup"
  description = "Athena Workgroup cho viec phat hien bat thuong va bao cao chi phi FinOps Watch"

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true

    result_configuration {
      output_location = "s3://${aws_s3_bucket.telemetry.bucket}/athena-query-result/"

      encryption_configuration {
        encryption_option = "SSE_KMS"
        kms_key_arn       = aws_kms_key.finops_key.arn
      }
    }
  }
}
