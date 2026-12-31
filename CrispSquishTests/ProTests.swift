import XCTest
import StoreKit
@MainActor
final class ProTests: XCTestCase {
    func testFreeShelfIncludesTheOriginalRowAndShowcaseToys() {
        let expected = Set(0...11).union([59, 57, 56, 54, 52, 50, 47, 44, 43, 42, 40, 39, 38, 37, 36])
        XCTAssertEqual(Art.toys.count, 60)
        XCTAssertEqual(Flavor.all.count, 12)
        XCTAssertEqual(ProCatalog.free, expected)
        XCTAssertEqual(ProCatalog.extraCount, 33)
        for access in [ProAccess.checking, .free, .unverified, .revoked] {
            XCTAssertEqual(Set(Art.toys.indices.filter { access.allows($0) }), expected)
        }
        for index in [-1, Art.toys.count, Int.max] {
            XCTAssertFalse(ProAccess.free.allows(index))
            XCTAssertFalse(ProAccess.owned.allows(index))
        }
    }

    func testOnlyVerifiedLiveNonConsumableForThisAppQualifies() {
        let id = "org.example.probe.pro"
        XCTAssertEqual(ProCatalog.productID, id)
        for revoked in [false, true] {
            XCTAssertNil(ProAccess.evaluate(id: id + ".other", type: .nonConsumable, verified: true, revoked: revoked))
            XCTAssertEqual(ProAccess.evaluate(id: id, type: .nonConsumable, verified: false, revoked: revoked), .unverified)
            XCTAssertEqual(ProAccess.evaluate(id: id, type: .consumable, verified: true, revoked: revoked), .unverified)
            XCTAssertEqual(ProAccess.evaluate(id: id, type: .autoRenewable, verified: true, revoked: revoked), .unverified)
            XCTAssertEqual(ProAccess.evaluate(id: id, type: .nonConsumable, verified: true, revoked: revoked),
                           revoked ? .revoked : .owned)
        }
    }

    func testPriceAndApprovalGateRepeatTapsButNeverBlockRecovery() {
        var checkout = ProCheckout()
        for access in [ProAccess.checking, .unverified, .owned] {
            XCTAssertFalse(checkout.begin(.buy, access: access, hasPrice: true))
        }
        XCTAssertFalse(checkout.begin(.buy, access: .free, hasPrice: false))
        XCTAssertTrue(checkout.begin(.restore, access: .free, hasPrice: false))
        XCTAssertFalse(checkout.begin(.restore, access: .free, hasPrice: false))
        XCTAssertFalse(checkout.begin(.buy, access: .free, hasPrice: true))
        checkout.end(.restoreFailed)
        XCTAssertEqual(checkout.notice, .restoreFailed)
        XCTAssertTrue(checkout.begin(.buy, access: .free, hasPrice: true))
        XCTAssertNil(checkout.notice)
        XCTAssertFalse(checkout.begin(.buy, access: .free, hasPrice: true))
        XCTAssertFalse(checkout.begin(.restore, access: .free, hasPrice: true))
        checkout.end(.cancelled)
        XCTAssertEqual(checkout.notice, .cancelled)
        XCTAssertTrue(checkout.begin(.buy, access: .free, hasPrice: true))
        checkout.awaitApproval()
        XCTAssertTrue(checkout.pending)
        XCTAssertFalse(checkout.begin(.buy, access: .free, hasPrice: true))
        XCTAssertTrue(checkout.begin(.restore, access: .free, hasPrice: false))
        checkout.finishRestore(access: .revoked)
        XCTAssertTrue(checkout.pending)
        checkout.confirmRequestEnded(access: .revoked)
        XCTAssertFalse(checkout.pending)
        XCTAssertTrue(checkout.canStart(.buy, access: .revoked, hasPrice: true))
    }

    func testPendingRetryNeedsASuccessfulRecheckAndExplicitConfirmation() {
        var checkout = ProCheckout(pending: true)
        for access in [ProAccess.free, .revoked, .unverified] {
            checkout.accessChanged(to: access)
            checkout.confirmRequestEnded(access: access)
            XCTAssertTrue(checkout.pending)
            XCTAssertTrue(checkout.begin(.restore, access: access, hasPrice: false))
            checkout.end(.restoreFailed)
            checkout.confirmRequestEnded(access: access)
            XCTAssertTrue(checkout.pending)
            XCTAssertTrue(checkout.begin(.restore, access: access, hasPrice: false))
            checkout.finishRestore(access: access)
            XCTAssertTrue(checkout.pending)
            XCTAssertFalse(checkout.canStart(.buy, access: access, hasPrice: true))
            if access == .unverified {
                XCTAssertNil(checkout.notice)
                checkout.confirmRequestEnded(access: access)
                XCTAssertTrue(checkout.pending)
            } else {
                XCTAssertEqual(checkout.notice, .approvalUnknown)
            }
        }
        XCTAssertTrue(checkout.begin(.restore, access: .free, hasPrice: false))
        checkout.finishRestore(access: .free)
        checkout.confirmRequestEnded(access: .free)
        XCTAssertFalse(checkout.pending)
        XCTAssertNil(checkout.action)
        XCTAssertNil(checkout.notice)
        XCTAssertTrue(checkout.canStart(.buy, access: .free, hasPrice: true))
    }

    func testNewOwnershipWinsOnlyForTheRequestThatSawIt() {
        for action in [ProCheckout.Action.buy, .restore] {
            let failure: ProCheckout.Notice = action == .buy ? .purchaseFailed : .restoreFailed
            let starts: [ProAccess] = action == .buy ? [.free, .revoked] : [.checking, .free, .revoked, .unverified]
            for start in starts {
                for result in [failure, .cancelled] {
                    var checkout = ProCheckout(pending: action == .restore)
                    XCTAssertTrue(checkout.begin(action, access: start, hasPrice: true))
                    checkout.accessChanged(to: .owned)
                    XCTAssertFalse(checkout.begin(.restore, access: .owned, hasPrice: true))
                    XCTAssertFalse(checkout.begin(.buy, access: .owned, hasPrice: true))
                    XCTAssertEqual(checkout.action, action)
                    checkout.end(result)
                    XCTAssertNil(checkout.notice)
                    XCTAssertNil(checkout.action)
                    XCTAssertFalse(checkout.pending)

                    XCTAssertTrue(checkout.begin(.restore, access: .owned, hasPrice: false))
                    let next: ProCheckout.Notice = result == .cancelled ? .cancelled : .restoreFailed
                    checkout.end(next)
                    XCTAssertEqual(checkout.notice, next)
                    XCTAssertNil(checkout.action)
                }
            }
        }
    }

    func testFailureRemainsUntilApprovalAndReturnsIfOwnershipIsLostBeforeCompletion() {
        for action in [ProCheckout.Action.buy, .restore] {
            let failure: ProCheckout.Notice = action == .buy ? .purchaseFailed : .restoreFailed
            for result in [failure, .cancelled] {
                var checkout = ProCheckout(pending: action == .restore)
                XCTAssertTrue(checkout.begin(action, access: .free, hasPrice: true))
                checkout.accessChanged(to: .unverified)
                checkout.end(result)
                XCTAssertEqual(checkout.notice, result)
                XCTAssertEqual(checkout.pending, action == .restore)
                checkout.accessChanged(to: .owned)
                XCTAssertNil(checkout.notice)
                XCTAssertFalse(checkout.pending)

                for lost in [ProAccess.revoked, .unverified, .free, .checking] {
                    checkout.accessChanged(to: .revoked)
                    XCTAssertTrue(checkout.begin(action, access: .revoked, hasPrice: true))
                    checkout.accessChanged(to: .owned)
                    checkout.accessChanged(to: lost)
                    checkout.end(result)
                    XCTAssertEqual(checkout.notice, result)
                    XCTAssertFalse(checkout.pending)
                    XCTAssertNil(checkout.action)
                }
            }
        }
    }

    func testFreshOwnershipPreservesSuccessfulRestore() {
        var checkout = ProCheckout()
        XCTAssertTrue(checkout.begin(.restore, access: .free, hasPrice: false))
        checkout.accessChanged(to: .owned)
        checkout.finishRestore(access: .owned)
        XCTAssertEqual(checkout.notice, .restored)
        XCTAssertNil(checkout.action)
    }

}
