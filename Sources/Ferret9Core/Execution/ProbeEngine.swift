import Foundation

public enum ProbeEngine {
    public static func run(_ item: StoredCredential, registry: ProviderRegistry = .shared) -> String {
        if let provider = registry.provider(for: item.kind) {
            return provider.probe(item: item)
        }
        return "已保存，类型 \(item.kind)"
    }

    public static func probeKube(_ item: StoredCredential) -> String {
        guard let doc = item.fields["document"] else { return "kubeconfig 缺失" }
        do {
            let file = try SecureFile.createTempFile(prefix: "ferret9-probe", extension: "yaml", data: Data(doc.utf8))
            defer { SecureFile.removeTempFile(file) }
            var args = ["--kubeconfig", file.path, "config", "view", "--minify", "-o", "jsonpath={.contexts[0].context.cluster}"]
            if let ctx = item.fields["context"], !ctx.isEmpty {
                args.insert(contentsOf: ["--context", ctx], at: 2)
            }
            let ran = try BrokerExecutor.runProcess(
                binary: BrokerExecutor.resolveBinary("kubectl"),
                arguments: args,
                cwd: nil,
                env: [:],
                timeoutSeconds: 15
            )
            let out = ran.combinedOutput
            return out.isEmpty ? "kubeconfig 可读" : "集群：\(out)"
        } catch {
            return "探测失败：\(error.localizedDescription)"
        }
    }

    public static func probeAliyun(_ item: StoredCredential) -> String {
        guard let k = item.fields["access_key_id"], let s = item.fields["access_key_secret"] else {
            return "字段缺失"
        }
        let region = item.fields["region"].flatMap { $0.isEmpty ? nil : $0 } ?? "cn-hangzhou"
        do {
            let url = try AliyunSignature.url(
                endpoint: "ecs.\(region).aliyuncs.com",
                parameters: [
                    "Action": "DescribeRegions",
                    "Version": "2014-05-26",
                    "AccessKeyId": k,
                    "RegionId": region,
                ],
                secret: s
            )
            let data = try httpGet(url, timeoutSeconds: 20)
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let code = obj?["Code"] as? String {
                return "阿里云 \(code)"
            }
            return "阿里云只读探测成功"
        } catch {
            return "探测失败：\(error.localizedDescription)"
        }
    }

    public static func mintFeishuTicket(app: String, secret: String) throws -> String {
        guard let body = ProviderHelpers.jsonText(["app_id": app, "app_secret": secret]) else {
            throw Ferret9Error.unavailable("飞书凭据无法编码")
        }
        let file = try SecureFile.createTempFile(prefix: "ferret9-feishu", data: Data(body.utf8))
        defer { SecureFile.removeTempFile(file) }
        let ran = try BrokerExecutor.runProcess(
            binary: BrokerExecutor.resolveBinary("curl"),
            arguments: [
                "-sS", "--max-time", "20", "-X", "POST", "-H", "Content-Type: application/json",
                "--data-binary", "@\(file.path)",
                "https://open.feishu.cn/open-apis/auth/v3/tenant_access_token/internal",
            ],
            cwd: nil,
            env: [:],
            timeoutSeconds: 25
        )
        guard let data = ran.stdout.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["code"] as? NSNumber)?.intValue == 0,
              let ticket = obj["tenant_access_token"] as? String, !ticket.isEmpty else {
            throw Ferret9Error.unavailable("飞书换票失败")
        }
        return ticket
    }

    static func httpGet(_ url: URL, timeoutSeconds: TimeInterval = 20) throws -> Data {
        final class Box: @unchecked Sendable {
            var data: Data?
            var statusCode: Int?
            var err: Error?
        }
        let box = Box()
        let group = DispatchGroup()
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutSeconds

        group.enter()
        let task = URLSession.shared.dataTask(with: request) { d, resp, e in
            box.data = d
            box.statusCode = (resp as? HTTPURLResponse)?.statusCode
            box.err = e
            group.leave()
        }
        task.resume()

        if group.wait(timeout: .now() + timeoutSeconds + 2) == .timedOut {
            task.cancel()
            throw Ferret9Error.timeout("HTTP 请求超时")
        }
        if let err = box.err { throw err }
        guard let data = box.data, !data.isEmpty else {
            throw Ferret9Error.unavailable("服务端返回空响应（HTTP \(box.statusCode ?? 0)）")
        }
        return data
    }
}
