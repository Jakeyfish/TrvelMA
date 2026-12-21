# 问题与建议

iOS 登录页、设置中的帮助与关于、到期只读页以及 Web 登录、设置、到期页和支持页均可进入。原有邮件入口保留。云端用户按账号读取，提交后按「查询进度」刷新。访客和本地用户每一条反馈有单独的私密查询码，关闭页面前请自行保存。服务器只存码的摘要，无法补发。反馈内容不自动包含账号密码、行程、客户列表或应用日志。用户需自行遮挡截图和文字中的个人资料。

管理 App 与 Web 后台从「客户反馈」按状态筛选，点入详情可查看设备信息和截图。只读管理员不能修改。写入沿用原有近期二次验证，冲突时重新打开。回复按顺序追加，管理员操作日志仅存分类、状态和修订号。管理员开启提醒后新反馈只推通用通知，用户查看回复无需授权通知。

## 发布前

1. 在隔离环境应用 202611300001_customer_feedback.sql。核对网关可信来源地址头和外部限流，匿名请求无可用地址时共用匿名额度。每个账号或匿名来源每小时最多 10 次提交请求，包含相同请求的重试。图片为单张 JPEG，上限 450000 字节。云端用户删除时级联删除反馈。上线前确定匿名反馈与截图保留期限和清理流程，更新商店隐私披露。
2. 在 Apple 开发者后台为 com.yunshengtech.appmanagement 单独开启推送，重新生成描述文件。直装开发签名对应开发推送环境，正式分发签名需显式设置 FEEDBACK_APNS_ENVIRONMENT=production。不要使用行程管家的专用推送密钥。
3. 为 feedback-push 配置 ADMIN_APNS_TEAM_ID、ADMIN_APNS_KEY_ID、ADMIN_APNS_PRIVATE_KEY 和独立随机 FEEDBACK_PUSH_SECRET。Vault 中 feedback_project_url 指向对应项目，feedback_push_secret 与函数一致。先部署函数并核验未授权访问被拒，再运行 supabase/ops/schedule-feedback-push.sql。推送仅包含通用提示，失败最多尝试五次。
4. 安装独立签名管理 App，开启新反馈提醒。用无业务资料的测试账号和未登录设备分别提交，验证通知、关闭提醒、附件、回复、状态、跨账号拒绝。验证通过后再发布客户端与 Web。
5. 需要回退时先停用名为 feedback-push 的定时任务，撤回客户端与 Web 更新、停用函数，撤销四个反馈函数对 anon、authenticated 和 service_role 的执行授权。保留私有表和审核日志，避免丢失已提交资料。

## 隔离自测

- node --test supabase/admin-tests/feedback.test.mjs
- python3 scripts/test-feedback-web.py
- python3 scripts/verify-localizations.py --shared-web
- 分别构建 Wishlist 与 AdminMobile，实际通知另做签名真机测试。
