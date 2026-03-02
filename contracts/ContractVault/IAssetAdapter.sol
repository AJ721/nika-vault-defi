// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IAssetAdapter
 * @notice Interface for the AssetAdapter contract.
 * @dev FractionalVault interacts with AssetAdapter exclusively
 *      through this interface. Every function the vault calls
 *      on assetAdapter must be declared here with exact signatures.
 */
interface IAssetAdapter {

    // ============ Enums ============
    // ✅ Declared here so FractionalVault can reference
    //    AssetType without importing AssetAdapter directly

    enum AssetType {
        ERC721,
        ERC1155
    }

    // ============ Structs ============

    // Used by getTrackedERC721s()
    struct AssetKey {
        address asset;
        uint256 tokenId;
    }

    // Used by getTrackedERC1155Deposits()
    struct ERC1155Key {
        address asset;
        uint256 tokenId;
        address depositor;
    }

    // ============ Events ============
    // ✅ Declared in the interface so external tooling
    //    (The Graph, ethers.js) can decode them without
    //    needing the full AssetAdapter ABI

    event ERC721Deposited(
        address indexed user,
        address indexed asset,
        uint256 tokenId
    );

    event ERC1155Deposited(
        address indexed user,
        address indexed asset,
        uint256 tokenId,
        uint256 amount
    );

    event AssetWithdrawn(
        address indexed asset,
        address indexed recipient,
        uint256 tokenId,
        uint256 amount,
        AssetType assetType
    );

    event AssetTransferred(
        address indexed asset,
        uint256 tokenId,
        uint256 amount,
        address indexed from,
        address indexed to,
        AssetType assetType
    );

    event AssetValuationUpdated(
        address indexed asset,
        uint256 oldValuation,
        uint256 newValuation
    );

    // ============ Deposit ============

    /**
     * @notice Deposit an ERC721 or ERC1155 asset into the adapter.
     * @dev    Adapter auto-detects asset type via ERC165.
     *         For ERC721: _amount is ignored (always 1).
     *         For ERC1155: _amount must be > 0.
     * @param _asset    The NFT contract address.
     * @param _tokenId  Token ID to deposit.
     * @param _amount   1 for ERC721, actual quantity for ERC1155.
     * @param _user     The original depositor — msg.sender in the vault.
     */
    function depositAsset(
        address _asset,
        uint256 _tokenId,
        uint256 _amount,
        address _user
    ) external;

    // ============ Withdrawal ============

    /**
     * @notice Withdraw an asset out of the adapter to a recipient.
     * @dev    Routes to internal ERC721 or ERC1155 handler automatically.
     *         Reverts if deposit is not active or depositor mismatch.
     * @param _asset      The NFT contract address.
     * @param _tokenId    Token ID to withdraw.
     * @param _amount     1 for ERC721, actual quantity for ERC1155.
     * @param _depositor  Who the deposit is recorded under in the adapter.
     * @param _recipient  Address that receives the asset.
     * @return bool       Always true — reverts on failure.
     */
    function withdrawAsset(
        address _asset,
        uint256 _tokenId,
        uint256 _amount,
        address _depositor,
        address _recipient
    ) external returns (bool);

    // ============ Transfer ============

    /**
     * @notice Transfer an asset between two addresses inside the adapter.
     * @dev    Updates internal records and calls safeTransferFrom.
     *         Does NOT change who the vault considers the depositor —
     *         that is vault-level logic.
     * @param _asset    The NFT contract address.
     * @param _tokenId  Token ID to transfer.
     * @param _amount   1 for ERC721, actual quantity for ERC1155.
     * @param _from     Current recorded owner inside the adapter.
     * @param _to       Recipient inside the adapter.
     */
    function transferAsset(
        address _asset,
        uint256 _tokenId,
        uint256 _amount,
        address _from,
        address _to
    ) external;

    // ============ Valuation ============

    /**
     * @notice Update the USD valuation stored for a deposit.
     * @dev    Called by the vault after receiving a Chainlink price update.
     *         Valuation is informational — does not affect share math directly.
     * @param _asset        The NFT contract address.
     * @param _tokenId      Token ID.
     * @param _depositor    Who the deposit is recorded under.
     *                      Pass address(0) for ERC721 (tokenId is unique key).
     * @param _newValuation New valuation in USD cents.
     */
    function updateValuation(
        address _asset,
        uint256 _tokenId,
        address _depositor,
        uint256 _newValuation
    ) external;

    // ============ Emergency ============

    /**
     * @notice Emergency withdraw a single ERC721 to recipient.
     * @dev    Bypasses depositor check — vault emergency use only.
     */
    function emergencyWithdrawERC721(
        address _asset,
        uint256 _tokenId,
        address _recipient
    ) external;

    /**
     * @notice Emergency withdraw all ERC1155 tokens for one position.
     */
    function emergencyWithdrawERC1155(
        address _asset,
        uint256 _tokenId,
        address _depositor,
        address _recipient
    ) external;

    /**
     * @notice Emergency sweep — withdraws ALL active deposits to recipient.
     * @dev    O(n) on tracked arrays. Only use in true emergency.
     */
    function emergencyWithdrawAll(address _recipient) external;

    // ============ Query — Deposit Info ============

    /**
     * @notice Get full deposit record for an ERC721 token.
     * @dev    ERC721 key is (asset, tokenId) — tokenId is globally unique per contract.
     */
    function getERC721DepositInfo(
        address _asset,
        uint256 _tokenId
    ) external view returns (
        address depositor,
        uint256 depositedAt,
        uint256 valuationInUSD,
        bool    isActive
    );

    /**
     * @notice Get full deposit record for an ERC1155 position.
     * @dev    ERC1155 key is (asset, tokenId, depositor) — same token
     *         can be held by multiple depositors simultaneously.
     */
    function getERC1155DepositInfo(
        address _asset,
        uint256 _tokenId,
        address _depositor
    ) external view returns (
        uint256 amount,
        uint256 depositedAt,
        uint256 valuationInUSD,
        bool    isActive
    );

    /**
     * @notice Get active ERC1155 balance for a depositor.
     * @dev    Returns 0 if deposit is inactive or never existed.
     */
    function getERC1155Balance(
        address _asset,
        uint256 _tokenId,
        address _depositor
    ) external view returns (uint256);

    // ============ Query — Status Checks ============

    /**
     * @notice Check if an ERC721 token is currently deposited and active.
     */
    function isERC721Deposited(
        address _asset,
        uint256 _tokenId
    ) external view returns (bool);

    /**
     * @notice Check if an ERC1155 position is currently active.
     */
    function isERC1155DepositActive(
        address _asset,
        uint256 _tokenId,
        address _depositor
    ) external view returns (bool);

    // ============ Query — Tracking ============

    /**
     * @notice Returns all tracked ERC721 (asset, tokenId) pairs ever deposited.
     * @dev    Includes inactive records. Filter isActive off-chain.
     */
    function getTrackedERC721s()
        external
        view
        returns (AssetKey[] memory);

    /**
     * @notice Returns all tracked ERC1155 (asset, tokenId, depositor) keys.
     */
    function getTrackedERC1155Deposits()
        external
        view
        returns (ERC1155Key[] memory);

    /**
     * @notice Returns only currently active ERC721 deposits.
     * @dev    Allocates a filtered memory array — do not call on-chain.
     */
    function getActiveERC721Deposits()
        external
        view
        returns (AssetKey[] memory);

    // ============ Query — Stats ============

    /**
     * @notice Adapter-level statistics.
     * @return totalERC721Tracked      All ERC721 (asset,tokenId) pairs ever seen.
     * @return totalERC1155Positions   All ERC1155 (asset,tokenId,depositor) keys ever seen.
     * @return totalUniqueDepositors   Unique addresses that have ever deposited.
     * @return tvlUSD                  Cached total value locked in USD cents.
     */
    function getAdapterStats() external view returns (
        uint256 totalERC721Tracked,
        uint256 totalERC1155Positions,
        uint256 totalUniqueDepositors,
        uint256 tvlUSD
    );

    /**
     * @notice Returns cached total portfolio value in USD cents.
     * @dev    Updated via updateValuation. For live sum use getTotalPortfolioValueLive().
     */
    function getTotalPortfolioValue() external view returns (uint256);

    /**
     * @notice Computes live TVL by summing all active deposit valuations.
     * @dev    O(n) — only call off-chain or in view contexts.
     */
    function getTotalPortfolioValueLive() external view returns (uint256);
}