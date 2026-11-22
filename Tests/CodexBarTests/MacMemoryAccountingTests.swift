import Darwin
import Foundation
import Testing
@testable import CodexBarCore

struct MacMemoryAccountingTests {
    @Test
    func `RAM includes inactive anonymous pages rather than the active queue`() {
        var vm = vm_statistics64()
        vm.active_count = 40
        vm.inactive_count = 400
        vm.internal_page_count = 300
        vm.external_page_count = 140
        vm.purgeable_count = 20
        vm.wire_count = 40
        vm.compressor_page_count = 10
        #expect(MacResourceReader.usedMemoryBytes(vm: vm, pageSize: 4096, totalMemory: 600 * 4096) == 330 * 4096)
    }

    @Test
    func `file cache growth does not inflate application RAM`() {
        var vm = vm_statistics64()
        vm.internal_page_count = 300
        vm.purgeable_count = 20
        vm.wire_count = 40
        vm.compressor_page_count = 10
        let before = MacResourceReader.usedMemoryBytes(vm: vm, pageSize: 16384, totalMemory: 16 << 30)
        vm.active_count = 200
        vm.inactive_count = 400
        vm.external_page_count = 300
        vm.free_count = 500
        vm.speculative_count = 100
        #expect(MacResourceReader.usedMemoryBytes(vm: vm, pageSize: 16384, totalMemory: 16 << 30) == before)
        #expect(before == 330 * 16384)
    }

    @Test
    func `purgeable accounting cannot underflow and physical memory bounds the result`() {
        var vm = vm_statistics64()
        vm.internal_page_count = 10
        vm.purgeable_count = 20
        vm.wire_count = 40
        vm.compressor_page_count = 10
        #expect(MacResourceReader.usedMemoryBytes(vm: vm, pageSize: 4096, totalMemory: 100 * 4096) == 50 * 4096)
        #expect(MacResourceReader.usedMemoryBytes(vm: vm, pageSize: 4096, totalMemory: 30 * 4096) == 30 * 4096)
    }

    @Test
    func `unavailable sizes or an overflowing byte count produce no invented reading`() {
        var vm = vm_statistics64()
        vm.internal_page_count = 2
        #expect(MacResourceReader.usedMemoryBytes(vm: vm, pageSize: 0, totalMemory: 16384) == nil)
        #expect(MacResourceReader.usedMemoryBytes(vm: vm, pageSize: 4096, totalMemory: 0) == nil)
        #expect(MacResourceReader.usedMemoryBytes(vm: vm, pageSize: .max, totalMemory: .max) == nil)
    }
}
