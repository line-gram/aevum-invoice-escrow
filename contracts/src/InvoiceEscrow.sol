// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @notice EIP-3009 (USDC-style) signed transfers. tUSD8 on Aevum implements this.
interface IERC3009 {
    function receiveWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;
}

/// @title InvoiceEscrow
/// @notice Stablecoin invoice + escrow on Aevum testnet (tUSD8).
///         The merchant opens an invoice for a buyer; the buyer pays tUSD8 into
///         escrow; funds release to the merchant only when the buyer confirms
///         receipt (or the delivery window passes undisputed); the buyer can
///         dispute, the merchant can refund, and an arbiter resolves disputes.
///         A buyer who never gets the goods back gets a refund instead of the
///         merchant keeping the money -- the missing piece in a plain checkout.
///
///         Flow:
///           Created -> Funded -> Delivered -> Released
///                          |           |-> Disputed -> Released / Refunded
///                          |-> Refunded (merchant refund / delivery deadline missed)
///           Created -> Expired (never funded, nothing to refund)
///
/// @dev The contract never decides prices. The merchant sets the amount when the
///      invoice is created; the app must check `invoiceOf(id).amount` before paying.
///      Invoice ids should be unguessable (random 32 bytes) so nobody can front-run
///      a payment for an invoice that is not theirs.
contract InvoiceEscrow {
    using SafeERC20 for IERC20;

    enum Status {
        Created, // invoice open, awaiting payment
        Funded, // buyer paid, funds locked in escrow
        Delivered, // merchant marked delivered, dispute window open
        Released, // funds paid out to merchant
        Refunded, // funds returned to buyer
        Disputed // buyer disputed, waiting for arbiter
    }

    struct Invoice {
        address buyer;
        uint256 amount;
        uint64 payBy; // buyer must fund before this time
        uint64 deliverBy; // merchant must mark delivered before this time
        uint64 disputeEnds; // set when delivered; buyer may dispute until then
        Status status;
    }

    IERC20 public immutable token;
    address public immutable merchant;
    address public immutable arbiter;

    /// @notice How long the buyer has to dispute after the merchant marks delivered.
    uint64 public constant DISPUTE_WINDOW = 3 days;

    mapping(bytes32 invoiceId => Invoice) private _invoices;

    event InvoiceCreated(bytes32 indexed invoiceId, address indexed buyer, uint256 amount, uint64 payBy, uint64 deliverBy);
    event Funded(bytes32 indexed invoiceId, address indexed payer, uint256 amount);
    event Delivered(bytes32 indexed invoiceId, uint64 disputeEnds);
    event ReceiptConfirmed(bytes32 indexed invoiceId);
    event Released(bytes32 indexed invoiceId, address indexed merchant, uint256 amount);
    event Refunded(bytes32 indexed invoiceId, address indexed buyer, uint256 amount);
    event Disputed(bytes32 indexed invoiceId, address indexed buyer);
    event DisputeResolved(bytes32 indexed invoiceId, bool releasedToMerchant);

    error ZeroAmount();
    error ZeroAddress();
    error NotMerchant();
    error NotBuyer();
    error NotArbiter();
    error UnknownInvoice(bytes32 invoiceId);
    error WrongStatus(bytes32 invoiceId, Status status);
    error PayDeadlinePassed(bytes32 invoiceId);
    error DeliveryDeadlinePassed(bytes32 invoiceId);
    error DeliveryDeadlineNotReached(bytes32 invoiceId);
    error BadDeadlines(bytes32 invoiceId);
    error DisputeWindowOpen(bytes32 invoiceId);
    error DisputeWindowClosed(bytes32 invoiceId);

    modifier onlyMerchant() {
        if (msg.sender != merchant) revert NotMerchant();
        _;
    }

    modifier onlyArbiter() {
        if (msg.sender != arbiter) revert NotArbiter();
        _;
    }

    constructor(IERC20 token_, address merchant_, address arbiter_) {
        if (address(token_) == address(0) || merchant_ == address(0) || arbiter_ == address(0)) {
            revert ZeroAddress();
        }
        token = token_;
        merchant = merchant_;
        arbiter = arbiter_;
    }

    /// @notice Merchant opens an invoice for `buyer`. Only the merchant can create invoices.
    function createInvoice(
        bytes32 invoiceId,
        address buyer,
        uint256 amount,
        uint64 payBy,
        uint64 deliverBy
    ) external onlyMerchant {
        if (buyer == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (_invoices[invoiceId].buyer != address(0)) revert WrongStatus(invoiceId, _invoices[invoiceId].status);
        if (payBy <= block.timestamp || deliverBy <= payBy) revert BadDeadlines(invoiceId);
        _invoices[invoiceId] = Invoice({
            buyer: buyer,
            amount: amount,
            payBy: payBy,
            deliverBy: deliverBy,
            disputeEnds: 0,
            status: Status.Created
        });
        emit InvoiceCreated(invoiceId, buyer, amount, payBy, deliverBy);
    }

    /// @notice Buyer funds the invoice with tUSD8 they approved to this contract.
    ///         Funds stay locked in escrow until release or refund.
    function pay(bytes32 invoiceId) external {
        Invoice storage inv = _invoice(invoiceId);
        if (msg.sender != inv.buyer) revert NotBuyer();
        if (inv.status != Status.Created) revert WrongStatus(invoiceId, inv.status);
        if (block.timestamp > inv.payBy) revert PayDeadlinePassed(invoiceId);
        inv.status = Status.Funded;
        emit Funded(invoiceId, msg.sender, inv.amount);
        token.safeTransferFrom(msg.sender, address(this), inv.amount);
    }

    /// @notice Buyer funds the invoice with an EIP-3009 `ReceiveWithAuthorization`.
    ///         The signed nonce must be `authorizationNonce(invoiceId)` so the signature
    ///         is bound to this invoice and cannot be replayed for another one.
    function payWithAuthorization(
        bytes32 invoiceId,
        address from,
        uint256 validAfter,
        uint256 validBefore,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external {
        Invoice storage inv = _invoice(invoiceId);
        if (from != inv.buyer) revert NotBuyer();
        if (inv.status != Status.Created) revert WrongStatus(invoiceId, inv.status);
        if (block.timestamp > inv.payBy) revert PayDeadlinePassed(invoiceId);
        inv.status = Status.Funded;
        emit Funded(invoiceId, from, inv.amount);
        IERC3009(address(token)).receiveWithAuthorization(
            from, address(this), inv.amount, validAfter, validBefore, authorizationNonce(invoiceId), v, r, s
        );
    }

    /// @notice Merchant marks the goods as delivered. Opens the dispute window.
    function markDelivered(bytes32 invoiceId) external onlyMerchant {
        Invoice storage inv = _invoice(invoiceId);
        if (inv.status != Status.Funded) revert WrongStatus(invoiceId, inv.status);
        if (block.timestamp > inv.deliverBy) revert DeliveryDeadlinePassed(invoiceId);
        inv.status = Status.Delivered;
        inv.disputeEnds = uint64(block.timestamp) + DISPUTE_WINDOW;
        emit Delivered(invoiceId, inv.disputeEnds);
    }

    /// @notice Buyer confirms receipt. Funds release to the merchant immediately.
    function confirmReceipt(bytes32 invoiceId) external {
        Invoice storage inv = _invoice(invoiceId);
        if (msg.sender != inv.buyer) revert NotBuyer();
        if (inv.status != Status.Delivered) revert WrongStatus(invoiceId, inv.status);
        _release(inv, invoiceId);
        emit ReceiptConfirmed(invoiceId);
    }

    /// @notice Merchant claims the funds once the dispute window passed with no dispute.
    function claimAfterDisputeWindow(bytes32 invoiceId) external onlyMerchant {
        Invoice storage inv = _invoice(invoiceId);
        if (inv.status != Status.Delivered) revert WrongStatus(invoiceId, inv.status);
        if (block.timestamp <= inv.disputeEnds) revert DisputeWindowOpen(invoiceId);
        _release(inv, invoiceId);
    }

    /// @notice Buyer disputes after delivery was marked. Funds freeze until the arbiter rules.
    function dispute(bytes32 invoiceId) external {
        Invoice storage inv = _invoice(invoiceId);
        if (msg.sender != inv.buyer) revert NotBuyer();
        if (inv.status != Status.Delivered) revert WrongStatus(invoiceId, inv.status);
        if (block.timestamp > inv.disputeEnds) revert DisputeWindowClosed(invoiceId);
        inv.status = Status.Disputed;
        emit Disputed(invoiceId, msg.sender);
    }

    /// @notice Arbiter resolves a dispute: true releases to the merchant, false refunds the buyer.
    function resolveDispute(bytes32 invoiceId, bool releaseToMerchant) external onlyArbiter {
        Invoice storage inv = _invoice(invoiceId);
        if (inv.status != Status.Disputed) revert WrongStatus(invoiceId, inv.status);
        if (releaseToMerchant) {
            _release(inv, invoiceId);
        } else {
            _refund(inv, invoiceId);
        }
        emit DisputeResolved(invoiceId, releaseToMerchant);
    }

    /// @notice Merchant refunds the buyer at any time while funds are locked.
    function refund(bytes32 invoiceId) external onlyMerchant {
        Invoice storage inv = _invoice(invoiceId);
        if (inv.status != Status.Funded && inv.status != Status.Delivered) {
            revert WrongStatus(invoiceId, inv.status);
        }
        _refund(inv, invoiceId);
    }

    /// @notice Buyer reclaims funds if the merchant never marked delivery by the deadline.
    function refundAfterDeliveryDeadline(bytes32 invoiceId) external {
        Invoice storage inv = _invoice(invoiceId);
        if (msg.sender != inv.buyer) revert NotBuyer();
        if (inv.status != Status.Funded) revert WrongStatus(invoiceId, inv.status);
        if (block.timestamp <= inv.deliverBy) revert DeliveryDeadlineNotReached(invoiceId);
        _refund(inv, invoiceId);
    }

    /// @notice The EIP-3009 nonce a buyer must sign to fund `invoiceId` through this contract.
    function authorizationNonce(bytes32 invoiceId) public view returns (bytes32) {
        return keccak256(abi.encode(address(this), invoiceId));
    }

    function invoiceOf(bytes32 invoiceId) external view returns (Invoice memory) {
        return _invoice(invoiceId);
    }

    function _invoice(bytes32 invoiceId) private view returns (Invoice storage) {
        if (_invoices[invoiceId].buyer == address(0)) revert UnknownInvoice(invoiceId);
        return _invoices[invoiceId];
    }

    function _release(Invoice storage inv, bytes32 invoiceId) private {
        inv.status = Status.Released;
        token.safeTransfer(merchant, inv.amount);
        emit Released(invoiceId, merchant, inv.amount);
    }

    function _refund(Invoice storage inv, bytes32 invoiceId) private {
        inv.status = Status.Refunded;
        token.safeTransfer(inv.buyer, inv.amount);
        emit Refunded(invoiceId, inv.buyer, inv.amount);
    }
}
