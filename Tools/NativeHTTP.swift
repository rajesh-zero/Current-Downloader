import Foundation
import Darwin

// Private, single-request helper. No browser cookies, persistent cache or credentials.
final class Stream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let output = FileHandle.standardOutput
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" && request.url?.user == nil ? request : nil)
    }
    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive response:URLResponse,
                    completionHandler:@escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        var fields = [String:String]()
        for (key,value) in http.allHeaderFields { fields[String(describing:key)] = String(describing:value) }
        do {
            var line = try JSONSerialization.data(withJSONObject:["status":http.statusCode,"headers":fields])
            line.append(10)
            try output.write(contentsOf:line)
            completionHandler(.allow)
        } catch { exit(2) }
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data) {
        do { try output.write(contentsOf:data) } catch { exit(2) }
    }
    func urlSession(_ session:URLSession, task:URLSessionTask,didFinishCollecting metrics:URLSessionTaskMetrics) {
        if let proto = metrics.transactionMetrics.last?.networkProtocolName {
            try? FileHandle.standardError.write(contentsOf:Data(proto.utf8))
        }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        exit(error == nil ? 0 : 1)
    }
}
struct Input: Decodable { let url:URL; let headers:[String:String] }
guard let request = try? JSONDecoder().decode(Input.self,from:FileHandle.standardInput.readDataToEndOfFile()),
      request.url.scheme == "https", request.url.user == nil else { exit(2) }
var operation = URLRequest(url:request.url,timeoutInterval:30)
operation.assumesHTTP3Capable = true
operation.allHTTPHeaderFields = request.headers
let config = URLSessionConfiguration.ephemeral
config.httpCookieStorage = nil
config.urlCredentialStorage = nil
config.urlCache = nil
let session = URLSession(configuration:config,delegate:Stream(),delegateQueue:nil)
session.dataTask(with:operation).resume()
dispatchMain()
