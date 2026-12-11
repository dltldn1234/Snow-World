import XCTest

final class ReleaseVersionTests: XCTestCase {
    func testVersionsCompareAsNumbers() {
        XCTAssertTrue(Release.isNewer("v0.10.0", than: "0.9.9"))
        XCTAssertTrue(Release.isNewer("v1.0", than: "0.3.0"))
        XCTAssertFalse(Release.isNewer("v0.3.0", than: "0.3.0"))
        XCTAssertFalse(Release.isNewer("v0.3", than: "0.3.0"))
        XCTAssertFalse(Release.isNewer("v0.2.9", than: "0.3.0"))
        XCTAssertFalse(Release.isNewer("nightly", than: "0.3.0"))
        XCTAssertFalse(Release.isNewer("v1.2.3.4", than: "0.3.0"))
    }

    func testAReleaseIsReadAndItsDownloadChecked() throws {
        let text = """
        {"tag_name":"v0.4.0","assets":[
          {"name":"SnowWorld.zip","browser_download_url":"https://example.com/a.zip","size":3,
           "digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"},
          {"name":"SnowWorld.exe","browser_download_url":"https://example.com/a.exe","size":1}]}
        """
        let release = try XCTUnwrap(Release.parse(Data(text.utf8)))
        XCTAssertEqual(release.tagName, "v0.4.0")
        let zip = try XCTUnwrap(release.asset(named: "SnowWorld.zip"))
        XCTAssertTrue(zip.isIntact(Data("abc".utf8)))
        XCTAssertFalse(zip.isIntact(Data("abd".utf8)))
        XCTAssertFalse(zip.isIntact(Data("abcd".utf8)))
        XCTAssertTrue(try XCTUnwrap(release.asset(named: "SnowWorld.exe")).isIntact(Data("x".utf8)))
        XCTAssertNil(release.asset(named: "other"))
    }
}
