import Foundation
import JavaScriptCore
import Testing

extension WebReviewTests {
    @Test func consoleScriptsLoadDevicesAndSendTap() async throws {
        let hub = try Hub()
        let (_, login) = try await hub.call("../", token: "wrong")
        let (page, console) = try await hub.call("../")
        let (status, devices) = try await hub.call("devices")
        try #require(page == 200 && status == 200, "\(page) \(status) \(devices)")
        let js = try #require(JSContext())
        js.exceptionHandler = { _, error in Issue.record("JavaScript: \(error?.toString() ?? "unknown")") }
        func captures(_ pattern: String, in page: String) throws -> [String] {
            let text = page as NSString
            return try NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
                .matches(in: page, range: NSRange(location: 0, length: text.length)).map { text.substring(with: $0.range(at: 1)) }
        }
        var scripts = [String]()
        for page in [login, console] {
            let handlers = try captures(#"\son[a-z]+="([^"]*)""#, in: page)
            let blocks = try captures(#"<script\b[^>]*>(.*?)</script>"#, in: page)
            try #require(!handlers.isEmpty || !blocks.isEmpty)
            for script in handlers + blocks {
                let parsed = js.evaluateScript("(function(event){\n" + script + "\n})")
                try #require(parsed?.isObject == true)
            }
            scripts += blocks
        }
        try #require(!scripts.isEmpty)
        let ids = try captures(#"\sid="([^"]+)""#, in: console)
        js.setObject(ids, forKeyedSubscript: "ids" as NSString)
        js.setObject(devices, forKeyedSubscript: "recording" as NSString)
        js.evaluateScript("""
        const location = {search:'?token=fixture'}, requests = [];
        class URLSearchParams { get(k){ return 'fixture'; } }
        function element(){
          return {children:[], style:{}, dataset:{}, append(...xs){this.children.push(...xs)},
                  appendChild(x){this.append(x)}, replaceChildren(...xs){this.children = xs},
                  classList:{toggle(name, on){this[name] = on}}, getBoundingClientRect(){return {left:10,top:20,width:200,height:400}}};
        }
        const nodes = Object.fromEntries(ids.map(id => [id, element()]));
        const document = {getElementById:id=>nodes[id], createElement:element, body:element()};
        function setInterval(){} function setTimeout(){}
        async function fetch(url, options={}){
          requests.push({url,...options});
          return {ok:false,json:async()=>url.startsWith('/api/devices') ? JSON.parse(recording) : {ok:true}};
        }
        """)
        for script in scripts { js.evaluateScript(script) }
        for _ in 0..<10 { js.evaluateScript("0") }
        #expect(js.evaluateScript("nodes.devs.children.length")?.toInt32() == 1)
        #expect(js.evaluateScript("nodes.devs.children[0].children[0].children[1]")?.toString() == "Fixture")
        #expect(js.evaluateScript("nodes.crumb.textContent.includes('Fixture')")?.toBool() == true)
        #expect(js.evaluateScript("document.body.classList['read-only']")?.toBool() == false)
        js.evaluateScript("""
        nodes.screen.onpointerdown({clientX:60,clientY:220});
        nodes.screen.onpointerup({clientX:60,clientY:220});
        """)
        let request = try #require(js.evaluateScript("requests.find(r=>r.method==='POST')")?.toDictionary())
        #expect(request["url"] as? String == "/api/action?token=fixture")
        let body = try #require(request["body"] as? String)
        let tap = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        #expect(tap["op"] as? String == "tap" && tap["udid"] as? String == "SIM-A")
        #expect(tap["x"] as? Double == 0.25 && tap["y"] as? Double == 0.5)
        let response = try await hub.call("action", body)
        #expect(response.0 == 200, "\(response.1)")
    }
}
