output "app_url" {
  description = "Public HTTP URL of the Nginx reverse proxy."
  value       = "http://${aws_instance.nginx.public_ip}"
}

output "nginx_public_ip" {
  value = aws_instance.nginx.public_ip
}

output "app01_public_ip" {
  value = aws_instance.app01.public_ip
}

output "private_ips" {
  value = {
    nginx = aws_instance.nginx.private_ip
    app01 = aws_instance.app01.private_ip
    db01  = aws_instance.db01.private_ip
    mq01  = aws_instance.mq01.private_ip
    rmq01 = aws_instance.rmq01.private_ip
  }
}

output "ssh_jump_command_db01" {
  description = "Example ProxyCommand to SSH into private instances via app01."
  value       = "ssh -i ~/.ssh/${var.key_name}.pem -o IdentitiesOnly=yes -o ProxyCommand=\"ssh -i ~/.ssh/${var.key_name}.pem -o IdentitiesOnly=yes -W %h:%p ec2-user@${aws_instance.app01.public_ip}\" ec2-user@${aws_instance.db01.private_ip}"
}
