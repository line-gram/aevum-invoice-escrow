// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {InvoiceEscrow} from "../src/InvoiceEscrow.sol";
import {MockUSD8} from "../src/mocks/MockUSD8.sol";
import {Signing} from "./Signing.sol";

contract InvoiceEscrowTest is Test {
    MockUSD8 token;
    InvoiceEscrow escrow;
    address merchant = makeAddr("merchant");
    address arbiter = makeAddr("arbiter");
    address buyer;
    uint256 buyerKey;
    address relayer = makeAddr("relayer");

    bytes32 constant INVOICE = keccak256("invoice-1");
    uint256 constant PRICE = 5e6; // 5 tUSD8

    function setUp() public {
        (buyer, buyerKey) = makeAddrAndKey("buyer");
        token = new MockUSD8();
        escrow = new InvoiceEscrow(IERC20(address(token)), merchant, arbiter);
        token.mint(buyer, 100e6);
    }

    function _create() internal {
        vm.prank(merchant);
        escrow.createInvoice(INVOICE, buyer, PRICE, uint64(block.timestamp + 1 days), uint64(block.timestamp + 7 days));
    }

    function _fund() internal {
        vm.startPrank(buyer);
        token.approve(address(escrow), PRICE);
        escrow.pay(INVOICE);
        vm.stopPrank();
    }

    function _fundedAndDelivered() internal {
        _create();
        _fund();
        vm.prank(merchant);
        escrow.markDelivered(INVOICE);
    }

    // ---------- create ----------

    function test_create_recordsInvoice() public {
        _create();
        InvoiceEscrow.Invoice memory inv = escrow.invoiceOf(INVOICE);
        assertEq(inv.buyer, buyer);
        assertEq(inv.amount, PRICE);
        assertEq(uint8(inv.status), uint8(InvoiceEscrow.Status.Created));
    }

    function test_create_onlyMerchant() public {
        vm.prank(buyer);
        vm.expectRevert(InvoiceEscrow.NotMerchant.selector);
        escrow.createInvoice(INVOICE, buyer, PRICE, uint64(block.timestamp + 1 days), uint64(block.timestamp + 7 days));
    }

    function test_create_rejectsDuplicateId() public {
        _create();
        vm.prank(merchant);
        vm.expectRevert(
            abi.encodeWithSelector(InvoiceEscrow.WrongStatus.selector, INVOICE, InvoiceEscrow.Status.Created)
        );
        escrow.createInvoice(INVOICE, buyer, PRICE, uint64(block.timestamp + 1 days), uint64(block.timestamp + 7 days));
    }

    function test_create_rejectsBadDeadlines() public {
        vm.prank(merchant);
        vm.expectRevert(abi.encodeWithSelector(InvoiceEscrow.BadDeadlines.selector, INVOICE));
        escrow.createInvoice(INVOICE, buyer, PRICE, uint64(block.timestamp + 7 days), uint64(block.timestamp + 1 days));
    }

    // ---------- pay (approve + call) ----------

    function test_pay_locksFundsInEscrow() public {
        _create();
        _fund();
        assertEq(token.balanceOf(address(escrow)), PRICE);
        assertEq(token.balanceOf(merchant), 0);
        assertEq(token.balanceOf(buyer), 95e6);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Funded));
    }

    function test_pay_onlyBuyer() public {
        _create();
        vm.prank(merchant);
        vm.expectRevert(InvoiceEscrow.NotBuyer.selector);
        escrow.pay(INVOICE);
    }

    function test_pay_revertsOnSecondPayment() public {
        _create();
        _fund();
        vm.prank(buyer);
        vm.expectRevert(
            abi.encodeWithSelector(InvoiceEscrow.WrongStatus.selector, INVOICE, InvoiceEscrow.Status.Funded)
        );
        escrow.pay(INVOICE);
    }

    function test_pay_revertsAfterPayDeadline() public {
        _create();
        vm.warp(block.timestamp + 1 days + 1);
        vm.startPrank(buyer);
        token.approve(address(escrow), PRICE);
        vm.expectRevert(abi.encodeWithSelector(InvoiceEscrow.PayDeadlinePassed.selector, INVOICE));
        escrow.pay(INVOICE);
        vm.stopPrank();
    }

    function test_pay_unknownInvoiceReverts() public {
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(InvoiceEscrow.UnknownInvoice.selector, keccak256("nope")));
        escrow.pay(keccak256("nope"));
    }

    // ---------- happy path: confirm receipt ----------

    function test_confirmReceipt_releasesToMerchant() public {
        _fundedAndDelivered();
        vm.prank(buyer);
        escrow.confirmReceipt(INVOICE);
        assertEq(token.balanceOf(merchant), PRICE);
        assertEq(token.balanceOf(address(escrow)), 0);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Released));
    }

    function test_confirmReceipt_onlyBuyer() public {
        _fundedAndDelivered();
        vm.prank(merchant);
        vm.expectRevert(InvoiceEscrow.NotBuyer.selector);
        escrow.confirmReceipt(INVOICE);
    }

    // ---------- claim after dispute window ----------

    function test_claimAfterDisputeWindow_releasesToMerchant() public {
        _fundedAndDelivered();
        uint64 ends = escrow.invoiceOf(INVOICE).disputeEnds;
        vm.warp(ends + 1);
        vm.prank(merchant);
        escrow.claimAfterDisputeWindow(INVOICE);
        assertEq(token.balanceOf(merchant), PRICE);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Released));
    }

    function test_claimBeforeWindowEnds_reverts() public {
        _fundedAndDelivered();
        vm.prank(merchant);
        vm.expectRevert(abi.encodeWithSelector(InvoiceEscrow.DisputeWindowOpen.selector, INVOICE));
        escrow.claimAfterDisputeWindow(INVOICE);
    }

    // ---------- dispute ----------

    function test_dispute_thenArbiterRefundsBuyer() public {
        _fundedAndDelivered();
        vm.prank(buyer);
        escrow.dispute(INVOICE);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Disputed));

        vm.prank(arbiter);
        escrow.resolveDispute(INVOICE, false);
        assertEq(token.balanceOf(buyer), 100e6);
        assertEq(token.balanceOf(merchant), 0);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Refunded));
    }

    function test_dispute_thenArbiterReleasesToMerchant() public {
        _fundedAndDelivered();
        vm.prank(buyer);
        escrow.dispute(INVOICE);
        vm.prank(arbiter);
        escrow.resolveDispute(INVOICE, true);
        assertEq(token.balanceOf(merchant), PRICE);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Released));
    }

    function test_dispute_onlyArbiterResolves() public {
        _fundedAndDelivered();
        vm.prank(buyer);
        escrow.dispute(INVOICE);
        vm.prank(merchant);
        vm.expectRevert(InvoiceEscrow.NotArbiter.selector);
        escrow.resolveDispute(INVOICE, true);
    }

    function test_dispute_afterWindowCloses_reverts() public {
        _fundedAndDelivered();
        uint64 ends = escrow.invoiceOf(INVOICE).disputeEnds;
        vm.warp(ends + 1);
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(InvoiceEscrow.DisputeWindowClosed.selector, INVOICE));
        escrow.dispute(INVOICE);
    }

    // ---------- refunds ----------

    function test_merchantRefund_returnsToBuyer() public {
        _create();
        _fund();
        vm.prank(merchant);
        escrow.refund(INVOICE);
        assertEq(token.balanceOf(buyer), 100e6);
        assertEq(token.balanceOf(address(escrow)), 0);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Refunded));
    }

    function test_refundAfterDeliveryDeadline_buyerReclaims() public {
        _create();
        _fund();
        vm.warp(block.timestamp + 7 days + 1);
        vm.prank(buyer);
        escrow.refundAfterDeliveryDeadline(INVOICE);
        assertEq(token.balanceOf(buyer), 100e6);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Refunded));
    }

    function test_refundAfterDeliveryDeadline_tooEarly_reverts() public {
        _create();
        _fund();
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(InvoiceEscrow.DeliveryDeadlineNotReached.selector, INVOICE));
        escrow.refundAfterDeliveryDeadline(INVOICE);
    }

    function test_markDelivered_afterDeadline_reverts() public {
        _create();
        _fund();
        vm.warp(block.timestamp + 7 days + 1);
        vm.prank(merchant);
        vm.expectRevert(abi.encodeWithSelector(InvoiceEscrow.DeliveryDeadlinePassed.selector, INVOICE));
        escrow.markDelivered(INVOICE);
    }

    // ---------- payWithAuthorization (EIP-3009, gasless for the buyer) ----------

    function _sign(uint256 validBefore) internal view returns (uint8 v, bytes32 r, bytes32 s) {
        Signing.Auth memory a = Signing.Auth({
            from: buyer,
            to: address(escrow),
            value: PRICE,
            validAfter: 0,
            validBefore: validBefore,
            nonce: escrow.authorizationNonce(INVOICE)
        });
        return Signing.signReceive(vm, buyerKey, token.DOMAIN_SEPARATOR(), a);
    }

    function test_payWithAuthorization_relayerSubmits() public {
        _create();
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(deadline);

        vm.prank(relayer); // the buyer never sends a transaction
        escrow.payWithAuthorization(INVOICE, buyer, 0, deadline, v, r, s);

        assertEq(token.balanceOf(address(escrow)), PRICE);
        assertEq(token.balanceOf(buyer), 95e6);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Funded));
    }

    function test_payWithAuthorization_signatureIsBoundToInvoice() public {
        _create();
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(deadline);

        // Same signature, different invoice id: the nonce no longer matches, so it fails.
        bytes32 other = keccak256("invoice-2");
        vm.prank(merchant);
        escrow.createInvoice(other, buyer, PRICE, uint64(block.timestamp + 1 days), uint64(block.timestamp + 7 days));
        vm.prank(relayer);
        vm.expectRevert(MockUSD8.InvalidSignature.selector);
        escrow.payWithAuthorization(other, buyer, 0, deadline, v, r, s);
    }

    // ---------- fuzz ----------

    function testFuzz_fullHappyPath(uint256 amount) public {
        amount = bound(amount, 1, 100e6);
        bytes32 id = keccak256(abi.encode(amount));
        token.mint(buyer, amount);
        vm.prank(merchant);
        escrow.createInvoice(id, buyer, amount, uint64(block.timestamp + 1 days), uint64(block.timestamp + 7 days));
        vm.startPrank(buyer);
        token.approve(address(escrow), amount);
        escrow.pay(id);
        vm.stopPrank();
        vm.prank(merchant);
        escrow.markDelivered(id);
        vm.prank(buyer);
        escrow.confirmReceipt(id);
        assertEq(token.balanceOf(merchant), amount);
    }
}
