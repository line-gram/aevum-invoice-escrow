// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {InvoiceEscrow} from "../../src/InvoiceEscrow.sol";
import {Signing} from "../Signing.sol";

interface ITUSD8 is IERC20 {
    function DOMAIN_SEPARATOR() external view returns (bytes32);
}

/// @notice Runs InvoiceEscrow against the REAL tUSD8 on a local fork of Aevum testnet.
///         No funds needed: `deal` writes a balance into the fork only.
///         Run with: make test-fork
contract EscrowForkTest is Test {
    ITUSD8 constant TUSD8 = ITUSD8(0x456569838f1d43009A91ebA4263147Afd7233483);

    address merchant = makeAddr("merchant");
    address arbiter = makeAddr("arbiter");
    address buyer;
    uint256 buyerKey;

    bytes32 constant INVOICE = keccak256("fork-invoice");
    uint256 constant PRICE = 5e6;

    function setUp() public {
        (buyer, buyerKey) = makeAddrAndKey("buyer");
        deal(address(TUSD8), buyer, 10e6);
    }

    function _escrow() internal returns (InvoiceEscrow) {
        return new InvoiceEscrow(TUSD8, merchant, arbiter);
    }

    function _create(InvoiceEscrow escrow) internal {
        vm.prank(merchant);
        escrow.createInvoice(INVOICE, buyer, PRICE, uint64(block.timestamp + 1 days), uint64(block.timestamp + 7 days));
    }

    function test_realTusd8_fullEscrowFlow() public {
        InvoiceEscrow escrow = _escrow();
        _create(escrow);

        vm.startPrank(buyer);
        TUSD8.approve(address(escrow), PRICE);
        escrow.pay(INVOICE);
        vm.stopPrank();
        assertEq(TUSD8.balanceOf(address(escrow)), PRICE);

        vm.prank(merchant);
        escrow.markDelivered(INVOICE);

        vm.prank(buyer);
        escrow.confirmReceipt(INVOICE);

        assertEq(TUSD8.balanceOf(merchant), PRICE);
        assertEq(TUSD8.balanceOf(address(escrow)), 0);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Released));
    }

    function test_realTusd8_gaslessPay_thenDispute_thenRefund() public {
        InvoiceEscrow escrow = _escrow();
        _create(escrow);

        uint256 deadline = block.timestamp + 1 hours;
        Signing.Auth memory a = Signing.Auth({
            from: buyer,
            to: address(escrow),
            value: PRICE,
            validAfter: 0,
            validBefore: deadline,
            nonce: escrow.authorizationNonce(INVOICE)
        });
        (uint8 v, bytes32 r, bytes32 s) = Signing.signReceive(vm, buyerKey, TUSD8.DOMAIN_SEPARATOR(), a);

        vm.prank(makeAddr("relayer"));
        escrow.payWithAuthorization(INVOICE, buyer, 0, deadline, v, r, s);
        assertEq(TUSD8.balanceOf(address(escrow)), PRICE);

        vm.prank(merchant);
        escrow.markDelivered(INVOICE);

        vm.prank(buyer);
        escrow.dispute(INVOICE);

        vm.prank(arbiter);
        escrow.resolveDispute(INVOICE, false);

        assertEq(TUSD8.balanceOf(buyer), 10e6);
        assertEq(TUSD8.balanceOf(merchant), 0);
        assertEq(uint8(escrow.invoiceOf(INVOICE).status), uint8(InvoiceEscrow.Status.Refunded));
    }

    function test_realTusd8_claimAfterDisputeWindow() public {
        InvoiceEscrow escrow = _escrow();
        _create(escrow);

        vm.startPrank(buyer);
        TUSD8.approve(address(escrow), PRICE);
        escrow.pay(INVOICE);
        vm.stopPrank();

        vm.prank(merchant);
        escrow.markDelivered(INVOICE);

        uint64 ends = escrow.invoiceOf(INVOICE).disputeEnds;
        vm.warp(ends + 1);
        vm.prank(merchant);
        escrow.claimAfterDisputeWindow(INVOICE);

        assertEq(TUSD8.balanceOf(merchant), PRICE);
    }
}
