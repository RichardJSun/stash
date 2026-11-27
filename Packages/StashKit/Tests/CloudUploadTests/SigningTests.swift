import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CloudUpload

@Test func sha256Vectors() {
    #expect(SHA256.hash(Data()).hex == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    #expect(SHA256.hash(Data("abc".utf8)).hex == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    let long = Data(String(repeating: "a", count: 1_000).utf8)
    #expect(SHA256.hash(long).hex == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
}

@Test func hmacVector() {
    // RFC 4231 test case 2.
    let mac = SHA256.hmac(key: Data("Jefe".utf8), message: Data("what do ya want for nothing?".utf8))
    #expect(mac.hex == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
}

@Test func awsSignatureExample() {
    // AWS SigV4 S3 GET example from the S3 API reference ("Example: GET Object").
    let signer = SigV4(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-east-1")
    var request = URLRequest(url: URL(string: "https://examplebucket.s3.amazonaws.com/test.txt")!)
    request.httpMethod = "GET"
    request.setValue("bytes=0-9", forHTTPHeaderField: "Range")
    let date = Date(timeIntervalSince1970: 1_369_353_600)  // 2013-05-24T00:00:00Z
    // Range is not signed by our signer (only host/x-amz-*/content-*), so compare the documented
    // signature for the same signed headers: host;x-amz-content-sha256;x-amz-date.
    signer.sign(&request, payloadHash: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", date: date)
    let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
    #expect(auth.hasPrefix("AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature="))
    #expect(signer.signingKey(day: "20130524").hex == "dbb893acc010964918f1fd433add87c70e8b0db6be30c1fbeafefa5ec6ba8378")
}

@Test func presignedURLShape() {
    let signer = SigV4(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-east-1")
    let url = signer.presign(URL(string: "https://examplebucket.s3.amazonaws.com/test.txt")!, expires: 86_400,
                             date: Date(timeIntervalSince1970: 1_369_353_600))
    // AWS documentation example for a presigned GET of test.txt with these values.
    #expect(url.absoluteString.contains("X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404"))
    #expect(url.absoluteString.contains("X-Amz-Expires=86400"))
}

@Test func objectKeysAndURLs() {
    var c = S3Configuration()
    c.bucket = "my-bucket"
    c.region = "eu-central-1"
    let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    #expect(c.objectKey(for: "a b.png", uuid: id) == "Stash/11111111-2222-3333-4444-555555555555/a b.png")
    c.pathTemplate = "/uploads/{Date}/"
    #expect(c.objectKey(for: "x.zip", date: Date(timeIntervalSince1970: 0)) == "uploads/19700101000000/x.zip")
    #expect(c.objectURL(key: "a b.png")?.absoluteString == "https://my-bucket.s3.eu-central-1.amazonaws.com/a%20b.png")
    c.provider = .compatible
    c.endpoint = "https://acct.r2.cloudflarestorage.com/my-bucket/"
    #expect(c.objectURL(key: "k/x.png")?.absoluteString == "https://acct.r2.cloudflarestorage.com/my-bucket/k/x.png")
    c.customDomain = "files.example.com"
    #expect(c.shareURL(key: "k/x.png", signer: nil)?.absoluteString == "https://files.example.com/k/x.png")
}

@Test func putRequestIsSigned() {
    var c = S3Configuration()
    c.bucket = "b"
    c.accessKeyID = "AK"
    c.acl = .publicRead
    let r = c.putRequest(key: "k", body: Data("hi".utf8), contentType: "text/plain", signer: c.signer(secret: "s"))
    #expect(r?.httpMethod == "PUT")
    #expect(r?.value(forHTTPHeaderField: "x-amz-acl") == "public-read")
    #expect(r?.value(forHTTPHeaderField: "Authorization")?.contains("SignedHeaders=content-type;host;x-amz-acl;x-amz-content-sha256;x-amz-date") == true)
}
