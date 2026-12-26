import Foundation

extension DeviceCatalog {
    /// 앱에 든 기본 카탈로그. gesturehub-devices 저장소의 catalog.json과 같은 내용이다
    /// (`gesturectl catalog show --builtin`으로 뽑아 저장소에 넣는다).
    ///
    /// HID usage는 10진수로 적는다. 예: 소비자 페이지 0x0C=12, Home 0x40=64, 전원 0x95=149,
    /// 전화 페이지 0x0B=11 / 0x2D=45(iPhone 동작 버튼), Apple 공급자 페이지 0xFF01=65281 / 0x200=512(Watch 동작 버튼),
    /// 0xFF00=65280 / 0x66=102(카메라 제어).
    static let builtinJSON = #"""
    {
      "schemaVersion": 1,
      "revision": 1,
      "updated": "2026-12-03",
      "families": [
        {
          "family": "phone",
          "label": "iPhone",
          "match": { "productFamily": ["iPhone"] },
          "capabilities": {
            "touch": true,
            "multiTouch": true,
            "hardwareKeyboard": true,
            "remote": false,
            "crown": { "kind": "none" },
            "buttons": {
              "action": { "page": 11, "usage": 45 },
              "camera": { "page": 65280, "usage": 102 }
            }
          }
        },
        {
          "family": "pad",
          "label": "iPad",
          "match": { "productFamily": ["iPad"] },
          "capabilities": {
            "touch": true,
            "multiTouch": true,
            "hardwareKeyboard": true,
            "remote": false,
            "crown": { "kind": "none" }
          }
        },
        {
          "family": "watch",
          "label": "Apple Watch",
          "match": { "productFamily": ["Apple Watch"] },
          "capabilities": {
            "touch": true,
            "multiTouch": false,
            "hardwareKeyboard": false,
            "remote": false,
            "crown": { "kind": "crown", "press": { "page": 12, "usage": 64 } },
            "buttons": {
              "side": { "page": 12, "usage": 149 },
              "action": { "page": 65281, "usage": 512 }
            }
          }
        },
        {
          "family": "tv",
          "label": "Apple TV",
          "match": { "productFamily": ["Apple TV"] },
          "capabilities": {
            "touch": false,
            "multiTouch": false,
            "hardwareKeyboard": true,
            "remote": true,
            "crown": { "kind": "none" }
          }
        },
        {
          "family": "vision",
          "label": "Apple Vision Pro",
          "match": { "productFamily": ["Apple Vision"] },
          "capabilities": {
            "touch": true,
            "multiTouch": true,
            "hardwareKeyboard": true,
            "remote": false,
            "crown": { "kind": "dial" }
          }
        }
      ],
      "profiles": [
        {
          "id": "iphone-duo",
          "label": "iPhone Duo",
          "note": "바깥·안쪽 화면 두 개와 힌지가 있는 접는 iPhone. 힌지를 움직이면 켜진 화면을 따라 미러링한다.",
          "match": { "productFamily": ["iPhone"], "deviceType": ["com.apple.CoreSimulator.SimDeviceType.iPhone-Duo*"] },
          "capabilities": {
            "hinge": true,
            "displays": { "count": 2, "followLit": true }
          }
        },
        {
          "id": "apple-watch-ultra",
          "label": "Apple Watch Ultra",
          "note": "왼쪽 주황색 동작 버튼이 있는 모델.",
          "match": { "productFamily": ["Apple Watch"], "name": ["Ultra"] },
          "capabilities": {
            "buttons": { "action": { "page": 65281, "usage": 512 } }
          }
        }
      ]
    }
    """#
}
