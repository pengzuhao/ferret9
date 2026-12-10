import Foundation

public enum Probe {
    public static func run(_ item: StoredCredential) -> String {
        switch item.kind {
        case "kubeconfig":
            return kube(item)
        case "aliyun":
            return aliyun(item)
        case "aws":
            return "已保存 aws"
        case "ossutil":
            return "已保存 ossutil，没有代发"
        case "cloudflare":
            let account = item.fields["account"] ?? "default"
            return "已保存 Cloudflare \(account)"
        case "feishu":
            return "已保存飞书应用凭据"
        case "redis":
            return "已保存 Redis \(item.fields["instance"] ?? item.name)，没有代发"
        case "private-key":
            return "已保存私钥，不提供探测"
        case "github":
            return "已保存 github"
        case "tcloud":
            return "已保存 tcloud"
        default:
            return "已保存，类型 \(item.kind)"
        }
    }

    private static func kube(_ item: StoredCredential) -> String {
        guard let doc = item.fields["document"] else { return "kubeconfig 缺失" }
        do {
            let file = try SecureFile.createTempFile(prefix: "ferret9-probe", extension: "yaml", data: Data(doc.utf8))
            defer { SecureFile.removeTempFile(file) }
            var args = ["--kubeconfig", file.path, "config", "view", "--minify", "-o", "jsonpath={.contexts[0].context.cluster}"]
            if let ctx = item.fields["context"], !ctx.isEmpty {
                args.insert(contentsOf: ["--context", ctx], at: 2)
            }
            let ran = try Runner.execute(Runner.binary("kubectl"), args, env: [:], timeoutSeconds: 15)
            let out = ran.combinedOutput
            return out.isEmpty ? "kubeconfig 可读" : "集群：\(out)"
        } catch {
            return "探测失败：\(error.localizedDescription)"
        }
    }

    private static func aliyun(_ item: StoredCredential) -> String {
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
            let data = try HTTP.get(url, timeoutSeconds: 20)
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            if let code = obj?["Code"] as? String {
                return "阿里云 \(code)"
            }
            return "阿里云只读探测成功"
        } catch {
            return "探测失败：\(error.localizedDescription)"
        }
    }
}

enum HTTP {
    final class Box: @unchecked Sendable {
        var data: Data?
        var statusCode: Int?
        var err: Error?
    }

    static func get(_ url: URL, timeoutSeconds: TimeInterval = 20) throws -> Data {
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

        let waited = group.wait(timeout: .now() + timeoutSeconds + 2)
        if waited == .timedOut {
            task.cancel()
            throw Ferret9Error.timeout("HTTP 请求超时")
        }
        if let err = box.err {
            throw err
        }
        guard let data = box.data, !data.isEmpty else {
            throw Ferret9Error.unavailable("服务端返回空响应（HTTP \(box.statusCode ?? 0)）")
        }
        return data
    }
}
