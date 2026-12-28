#!/usr/bin/env swift
// Direct BLE tool to pair/unpair Even G2 glasses directly with our Flipper Zero (EVEN R1)
// via DevCfgDataPackage (sid=0x80, commandId=RING_CONNECT_INFO=6).
// Connects to BOTH G2 arms (L + R) like MentraOS G2.kt and keeps heartbeats alive while watching
// for G2's async RING_CONNECT_INFO status notification (connRet: 1=ok, 8=timeout, 22=disc, 62=failed).
//
// Usage:
//   swift tools/pair_g2_ring.swift --scan
//   swift tools/pair_g2_ring.swift --pair C0:E1:26:XX:XX:XX [--name "EVEN R1_XXXXXX"] [--rev] [--hold 20]
//   swift tools/pair_g2_ring.swift --unpair C0:E1:26:XX:XX:XX
//   swift tools/pair_g2_ring.swift --ring-hold 1 [--dry-run]
//
// From https://github.com/KennethAshley/even-g2-ring (commit 4893b84), GPL-3.0.
// Modified 2026-12-28 for G2 Remote: added --ring-hold and --dry-run, and wait for both arms to be ready.

import Foundation
import CoreBluetooth

let CHAR_WRITE_UUID = CBUUID(string: "00002760-08c2-11e1-9073-0e8ac72e5401")
let CHAR_NOTIFY_UUID = CBUUID(string: "00002760-08c2-11e1-9073-0e8ac72e5402")

func crc16CCITT(_ data: [UInt8]) -> UInt16 {
    var crc: UInt16 = 0xFFFF
    for b in data {
        crc ^= UInt16(b) << 8
        for _ in 0..<8 {
            crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) : (crc << 1)
        }
    }
    return crc
}

func encodeVarint(_ value: UInt64) -> [UInt8] {
    var v = value
    var out: [UInt8] = []
    while v > 0x7F {
        out.append(UInt8((v & 0x7F) | 0x80))
        v >>= 7
    }
    out.append(UInt8(v & 0x7F))
    return out
}

func pbVarint(_ field: UInt64, _ val: UInt64) -> [UInt8] {
    encodeVarint((field << 3) | 0) + encodeVarint(val)
}

func pbBytes(_ field: UInt64, _ bytes: [UInt8]) -> [UInt8] {
    encodeVarint((field << 3) | 2) + encodeVarint(UInt64(bytes.count)) + bytes
}

func buildPacket(seq: UInt8, sid: UInt8, flag: UInt8, payload: [UInt8]) -> Data {
    let header: [UInt8] = [0xAA, 0x21, seq, UInt8(payload.count + 2), 0x01, 0x01, sid, flag]
    let crc = crc16CCITT(payload)
    return Data(header + payload + [UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF)])
}

func buildAuthPackets() -> [Data] {
    let ts = UInt64(Date().timeIntervalSince1970)
    let tsVar = encodeVarint(ts)
    let txid: [UInt8] = [0xE8, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]
    let p3: [UInt8] = [0x08, 0x80, 0x01, 0x10, 0x0F, 0x82, 0x08, 0x11, 0x08] + tsVar + [0x10] + txid
    let p7: [UInt8] = [0x08, 0x80, 0x01, 0x10, 0x13, 0x82, 0x08, 0x11, 0x08] + tsVar + [0x10] + txid
    return [
        buildPacket(seq: 1, sid: 0x80, flag: 0x00, payload: [0x08, 0x04, 0x10, 0x0C, 0x1A, 0x04, 0x08, 0x01, 0x10, 0x04]),
        buildPacket(seq: 2, sid: 0x80, flag: 0x20, payload: [0x08, 0x05, 0x10, 0x0E, 0x22, 0x02, 0x08, 0x02]),
        buildPacket(seq: 3, sid: 0x80, flag: 0x20, payload: p3),
        buildPacket(seq: 4, sid: 0x80, flag: 0x00, payload: [0x08, 0x04, 0x10, 0x10, 0x1A, 0x04, 0x08, 0x01, 0x10, 0x04]),
        buildPacket(seq: 5, sid: 0x80, flag: 0x00, payload: [0x08, 0x04, 0x10, 0x11, 0x1A, 0x04, 0x08, 0x01, 0x10, 0x04]),
        buildPacket(seq: 6, sid: 0x80, flag: 0x20, payload: [0x08, 0x05, 0x10, 0x12, 0x22, 0x02, 0x08, 0x01]),
        buildPacket(seq: 7, sid: 0x80, flag: 0x20, payload: p7),
    ]
}

func parseMac(_ str: String) -> [UInt8] {
    let hex = str.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
    guard hex.count == 12 else {
        fputs("Invalid MAC address: \(str)\n", stderr)
        exit(2)
    }
    var bytes: [UInt8] = []
    var idx = hex.startIndex
    for _ in 0..<6 {
        let next = hex.index(idx, offsetBy: 2)
        bytes.append(UInt8(hex[idx..<next], radix: 16) ?? 0)
        idx = next
    }
    return bytes
}

func hexStr(_ data: Data) -> String {
    data.map { String(format: "%02X", $0) }.joined(separator: " ")
}

enum Mode { case scan, pair, unpair, ringHold }
// What a ring long press does: 0 none, 1 Even AI, 2 menu, 3 quick note, ...
var holdApp: UInt64 = 1
var dryRun = false

let args = CommandLine.arguments
var mode: Mode = .scan
var macArg = ""
var ringName = ""
var reverseMac = false
var holdSec = 18.0
var sendToBoth = false

var i = 1
while i < args.count {
    switch args[i] {
    case "--scan": mode = .scan
    case "--pair":
        mode = .pair
        if i + 1 < args.count { i += 1; macArg = args[i] }
    case "--unpair":
        mode = .unpair
        if i + 1 < args.count { i += 1; macArg = args[i] }
    case "--ring-hold":
        mode = .ringHold
        if i + 1 < args.count { i += 1; holdApp = UInt64(args[i]) ?? 1 }
    case "--dry-run":
        dryRun = true
    case "--name":
        if i + 1 < args.count { i += 1; ringName = args[i] }
    case "--hold":
        if i + 1 < args.count { i += 1; holdSec = Double(args[i]) ?? 18.0 }
    case "--rev":
        reverseMac = true
    case "--both":
        sendToBoth = true
    default: break
    }
    i += 1
}

// G2SettingPackage{1:1, 2:magic, 3:{13:{2:{1:app, 2:displayOffEnable}}}} on sid 0x09, right arm
let holdMagic: UInt64 = 201
func buildRingHold(seq: UInt8) -> Data {
    let ring = pbVarint(1, holdApp) + pbVarint(2, 1)
    let payload = pbVarint(1, 1) + pbVarint(2, holdMagic) + pbBytes(3, pbBytes(13, pbBytes(2, ring)))
    return buildPacket(seq: seq, sid: 0x09, flag: 0x20, payload: payload)
}
if dryRun { print(hexStr(buildRingHold(seq: 8))); exit(0) }

class ArmState {
    let side: String
    let peripheral: CBPeripheral
    var writeChar: CBCharacteristic?
    var notifyChar: CBCharacteristic?
    var notifyRequested = false
    var ready = false
    var authed = false
    var seq: UInt8 = 8
    var magic: UInt64 = 0x14

    init(side: String, peripheral: CBPeripheral) {
        self.side = side
        self.peripheral = peripheral
    }
}

class G2Pairer: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    var cm: CBCentralManager!
    var arms: [String: ArmState] = [:]
    var seenNames = Set<String>()
    var ringCmdSent = false
    var holdAcked = false
    var holdRefused = false
    var done = false

    override init() {
        super.init()
        cm = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            print("Bluetooth state: \(central.state.rawValue)")
            return
        }
        print("Scanning for Even G2 (L & R)...")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        if name.isEmpty { return }
        let upper = name.uppercased()
        if upper.contains("EVEN") || upper.contains("G2_") {
            if !seenNames.contains(name) {
                seenNames.insert(name)
                let mfg = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map(hexStr) ?? "-"
                print("FOUND: \(name)  RSSI=\(RSSI)  mfg=\(mfg)")
            }
            if mode == .scan { return }
            if upper.contains("G2") {
                let side: String? = upper.contains("_R_") ? "R" : (upper.contains("_L_") ? "L" : nil)
                if let s = side, arms[s] == nil {
                    print("Connecting to \(s) arm: \(name)...")
                    arms[s] = ArmState(side: s, peripheral: peripheral)
                    peripheral.delegate = self
                    central.connect(peripheral, options: nil)
                    if arms["L"] != nil && arms["R"] != nil {
                        central.stopScan()
                    }
                }
            }
        }
    }

    func armFor(_ peripheral: CBPeripheral) -> ArmState? {
        arms.values.first { $0.peripheral.identifier == peripheral.identifier }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let arm = armFor(peripheral) else { return }
        print("[\(arm.side)] Connected. Discovering services...")
        peripheral.discoverServices(nil)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for svc in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: svc)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let arm = armFor(peripheral) else { return }
        for c in service.characteristics ?? [] {
            if c.uuid == CHAR_WRITE_UUID { arm.writeChar = c }
            if c.uuid == CHAR_NOTIFY_UUID { arm.notifyChar = c }
        }
        if let n = arm.notifyChar, arm.writeChar != nil, !arm.notifyRequested {
            arm.notifyRequested = true
            peripheral.setNotifyValue(true, for: n)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.isNotifying, let arm = armFor(peripheral), let w = arm.writeChar, !arm.ready else { return }
        arm.ready = true
        print("[\(arm.side)] Sending 7-packet G2 auth...")
        var delay = 0.05
        for pkt in buildAuthPackets() {
            let p = pkt
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                peripheral.writeValue(p, for: w, type: .withoutResponse)
            }
            delay += 0.13
        }

        // Wait until R arm is ready (and give L arm 1.5s to join), then send RING_CONNECT_INFO
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.8) {
            arm.authed = true
            self.maybeSendRingCommand()
        }
    }

    func maybeSendRingCommand() {
        if ringCmdSent { return }
        if mode == .ringHold {
            guard let right = arms["R"], right.authed, let rw = right.writeChar else { return }
            ringCmdSent = true
            let pkt = buildRingHold(seq: right.seq)
            right.seq &+= 1
            print("[R] TX ring long press = \(holdApp): \(hexStr(pkt))")
            right.peripheral.writeValue(pkt, for: rw, type: .withoutResponse)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                print(self.holdRefused ? "RESULT: the glasses REFUSED the setting." : self.holdAcked ? "RESULT: the glasses accepted the setting." : "RESULT: no answer from the glasses.")
                for arm in self.arms.values { self.cm.cancelPeripheralConnection(arm.peripheral) }
                self.done = true
            }
            return
        }
        guard let right = arms["R"], right.authed, let rw = right.writeChar else { return }
        // The left arm may own the ring: never send before it is ready too.
        if sendToBoth && arms["L"]?.authed != true { print("Waiting for the left arm..."); return }
        ringCmdSent = true

        let parsedMac = parseMac(macArg)
        let macBytes = reverseMac ? Array(parsedMac.reversed()) : parsedMac
        let effectiveName = ringName.isEmpty
            ? String(format: "EVEN R1_%02X%02X%02X", parsedMac[3], parsedMac[4], parsedMac[5])
            : ringName
        let connect: UInt64 = (mode == .pair) ? 1 : 0
        var ringInfo = pbVarint(1, connect) + pbBytes(2, macBytes)
        if !effectiveName.isEmpty && mode == .pair {
            ringInfo += pbBytes(3, Array(effectiveName.utf8))
        }
        let devCfg = pbVarint(1, 6) + pbVarint(2, right.magic) + pbBytes(5, ringInfo)
        let pkt = buildPacket(seq: right.seq, sid: 0x80, flag: 0x00, payload: devCfg)
        right.seq &+= 1; right.magic += 1

        print("[R] TX RING_CONNECT_INFO(connect=\(connect == 1)) mac=\(macBytes.map{String(format:"%02X",$0)}.joined(separator:":")) name=\(effectiveName)")
        print("[R] TX: \(hexStr(pkt))")
        right.peripheral.writeValue(pkt, for: rw, type: .withoutResponse)

        if sendToBoth, let left = arms["L"], left.ready, let lw = left.writeChar {
            let lpkt = buildPacket(seq: left.seq, sid: 0x80, flag: 0x00, payload: devCfg)
            left.seq &+= 1; left.magic += 1
            print("[L] TX: \(hexStr(lpkt))")
            left.peripheral.writeValue(lpkt, for: lw, type: .withoutResponse)
        }

        // Keep link alive with BASE_CONN_HEART_BEAT (cmd=14) every 3s while listening for async ring status
        var t = 3.0
        while t < holdSec {
            let delay = t
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                for arm in self.arms.values where arm.ready {
                    guard let w = arm.writeChar else { continue }
                    let hb = pbVarint(1, 14) + pbVarint(2, arm.magic) + pbBytes(13, [])
                    let hp = buildPacket(seq: arm.seq, sid: 0x80, flag: 0x00, payload: hb)
                    arm.seq &+= 1; arm.magic += 1
                    arm.peripheral.writeValue(hp, for: w, type: .withoutResponse)
                }
            }
            t += 3.0
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + holdSec) {
            print("Done listening (\(Int(holdSec))s). Disconnecting from G2...")
            for arm in self.arms.values {
                self.cm.cancelPeripheralConnection(arm.peripheral)
            }
            self.done = true
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let val = characteristic.value, let arm = armFor(peripheral) else { return }
        print("[\(arm.side)] RX: \(hexStr(val))")
        // reply on sid 0x09 echoing magic 201 (field 2 = 10 C9 01)
        let b = [UInt8](val)
        if mode == .ringHold, arm.side == "R", b.count > 12, b[6] == 0x09,
           (8..<(b.count - 2)).contains(where: { b[$0] == 0x10 && b[$0 + 1] == 0xC9 && b[$0 + 2] == 0x01 }) {
            holdAcked = true
            // DeviceRespondToAPP{1: magic, 2: receiveFlag}; a missing or zero flag means success
            holdRefused = (8..<(b.count - 5)).contains(where: {
                b[$0] == 0x08 && b[$0 + 1] == 0xC9 && b[$0 + 2] == 0x01 && b[$0 + 3] == 0x10 && b[$0 + 4] != 0 })
        }
    }
}

setlinebuf(stdout)
let runner = G2Pairer()
let totalTimeout = mode == .scan ? 5.0 : (holdSec + 10.0)
let deadline = Date(timeIntervalSinceNow: totalTimeout)
while !runner.done && Date() < deadline {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
}
if mode != .scan && runner.arms["R"] == nil {
    print("RESULT: glasses not found. Turn off phone Bluetooth briefly and ensure glasses are open/awake.")
    exit(1)
}
