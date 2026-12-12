import Foundation

let sample: [String: Any] = ["states":["work","request","fail","done"],"quiet":false,"id":"sensitive"]
let mixed = Signal(sample)!
precondition(mixed.codes == "wqfd" && mixed.alert)
precondition(mixed.summary == "Ждут ответа 1 · Ошибки 1 · В работе 1 · Готово 1")
precondition(Signal(["states":["unknown"],"quiet":false]) == nil)
precondition(Signal(["states":["done"],"quiet":true,"hidden":true]) == nil)
precondition(Signal(["offline":true]) == nil)
precondition(Signal(["quiet":true,"states":[String]()])!.codes.isEmpty)
let big = Signal(["states":Array(repeating:"request",count:580),"quiet":true])!
let bytes = try JSONEncoder().encode(big)
precondition(bytes.count < 4096)
let data = try JSONEncoder().encode(mixed)
precondition(!String(decoding:data,as:UTF8.self).contains("sensitive"))
print("Signal OK")

precondition(Delivery(["offline":true]) == .offline)
precondition(Delivery(["hidden":true,"states":[],"quiet":true] as [String: Any]) == .hidden)
precondition(Delivery(sample) == .live(mixed))
print("Recovery and privacy are distinct")
