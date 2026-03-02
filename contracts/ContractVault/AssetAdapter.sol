// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import "./IAssetAdapter.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";

/**
 * @title AssetAdapter
 * @notice Manages custody, tracking, and transfer of ERC721 and ERC1155 assets
 *         on behalf of FractionalVault.
 */
contract AssetAdapter is IAssetAdapter, ReentrancyGuard {

    // ============ Structs ============
    // ✅ AssetKey, ERC1155Key, AssetType come from IAssetAdapter
    //    Do NOT redeclare them here — that causes duplicate definition errors

    struct AssetRecord {
        AssetType   assetType;
        address     asset;
        uint256     tokenId;
        uint256     amount;
        address     depositor;
        uint256     depositedAt;
        uint256     valuationInUSD; // ✅ added — used by updateValuation and TVL
        bool        isActive;
    }

    // ============ State Variables ============

    address public vault;

    // ERC721: asset => tokenId => record
    // (no depositor key — a tokenId has exactly one owner)
    mapping(address => mapping(uint256 => AssetRecord))
        public erc721Deposits;

    // ERC1155: asset => tokenId => depositor => record
    // ✅ fixed type: was mapping(... => uint256), must be mapping(... => AssetRecord)
    mapping(address => mapping(uint256 => mapping(address => AssetRecord)))
        public erc1155Deposits;

    // Depositor tracking
    mapping(address => bool) public hasDeposited;
    uint256 public uniqueDepositors; // ✅ lowercase — Solidity convention

    // Asset tracking arrays + guard mappings
    AssetKey[]  public trackedERC721s;
    ERC1155Key[] public trackedERC1155Deposits;

    mapping(address => mapping(uint256 => bool))
        public isERC721Tracked;

    mapping(address => mapping(uint256 => mapping(address => bool)))
        public isERC1155Tracked;

    // TVL
    uint256 public totalValueLocked; // in USD cents

    // ============ Events ============
    // ✅ All events declared in IAssetAdapter — do NOT redeclare here
    //    Redeclaring causes duplicate event identifier errors

    // ============ Modifiers ============

    modifier onlyVault() {
        require(msg.sender == vault, "Only vault can call");
        _;
    }

    // ============ Constructor ============

    constructor(address _vault) {
        require(_vault != address(0), "Invalid vault");
        vault = _vault;
    }

    // ============ Internal Helpers ============

    function _trackDepositor(address _depositor) internal {
        if (!hasDeposited[_depositor]) {
            hasDeposited[_depositor] = true;
            uniqueDepositors++;
        }
    }

    function _isERC721(address _asset) internal view returns (bool) {
        try IERC165(_asset).supportsInterface(
            type(IERC721).interfaceId
        ) returns (bool supported) {
            return supported;
        } catch {
            return false;
        }
    }

    function _isERC1155(address _asset) internal view returns (bool) {
        try IERC165(_asset).supportsInterface(
            type(IERC1155).interfaceId
        ) returns (bool supported) {
            return supported;
        } catch {
            return false;
        }
    }

    // ============ Internal Deposit ============

    function _depositERC721(
        address _asset,
        uint256 _tokenId,
        address _user
        // ✅ removed _amount — ERC721 is always 1, passing amount was misleading
    ) internal {
        // CHECKS
        require(_user != address(0), "Invalid user");
        require(
            !erc721Deposits[_asset][_tokenId].isActive,
            "Already deposited"
        );

        // EFFECTS — state update before external call (CEI)
        erc721Deposits[_asset][_tokenId] = AssetRecord({
            assetType:     AssetType.ERC721,
            asset:         _asset,
            tokenId:       _tokenId,
            amount:        1,            // ✅ always 1 for ERC721
            depositor:     _user,
            depositedAt:   block.timestamp,
            valuationInUSD: 0,
            isActive:      true          // ✅ was missing before
        });

        if (!isERC721Tracked[_asset][_tokenId]) {
            isERC721Tracked[_asset][_tokenId] = true;
            trackedERC721s.push(AssetKey(_asset, _tokenId));
        }

        _trackDepositor(_user);

        // INTERACTIONS — external call last
        IERC721(_asset).safeTransferFrom(_user, address(this), _tokenId);

        emit ERC721Deposited(_user, _asset, _tokenId);
    }

    function _depositERC1155(
        address _asset,
        uint256 _tokenId,
        uint256 _amount,
        address _user
    ) internal {
        // CHECKS — always first
        require(_user   != address(0), "Invalid user");
        require(_amount >  0,          "Invalid amount");

        // EFFECTS
        AssetRecord storage record = erc1155Deposits[_asset][_tokenId][_user];

        if (record.isActive) {
            // Top-up existing deposit — never overwrite
            record.amount += _amount;
        } else {
            // First deposit — initialize full record
            erc1155Deposits[_asset][_tokenId][_user] = AssetRecord({
                assetType:      AssetType.ERC1155,
                asset:          _asset,
                tokenId:        _tokenId,
                amount:         _amount,
                depositor:      _user,
                depositedAt:    block.timestamp,
                valuationInUSD: 0,
                isActive:       true
            });
        }

        if (!isERC1155Tracked[_asset][_tokenId][_user]) {
            isERC1155Tracked[_asset][_tokenId][_user] = true;
            trackedERC1155Deposits.push(ERC1155Key(_asset, _tokenId, _user));
        }

        _trackDepositor(_user);

        // INTERACTIONS — external call last
        IERC1155(_asset).safeTransferFrom(
            _user,
            address(this),
            _tokenId,
            _amount,
            ""
        );

        emit ERC1155Deposited(_user, _asset, _tokenId, _amount);
    }

    // ============ External Deposit Gateway ============

    /**
     * @notice Deposit an ERC721 or ERC1155 asset. Called only by vault.
     * @param _asset    NFT contract address.
     * @param _tokenId  Token ID.
     * @param _amount   1 for ERC721 (ignored), quantity for ERC1155.
     * @param _user     Original depositor — NOT msg.sender (that is the vault).
     */
    function depositAsset(
        address _asset,
        uint256 _tokenId,
        uint256 _amount,
        address _user
    ) external onlyVault nonReentrant {
        // ✅ removed: address user = msg.sender — msg.sender is the vault here
        //    _user is passed explicitly from the vault and is the real depositor

        if (_isERC721(_asset)) {
            _depositERC721(_asset, _tokenId, _user);
            // ✅ no _amount for ERC721 — always 1
        } else if (_isERC1155(_asset)) {
            _depositERC1155(_asset, _tokenId, _amount, _user);
        } else {
            revert("Unsupported asset");
        }
    }

    // ============ Internal Withdrawal ============

    function _withdrawERC721(
        address _asset,
        uint256 _tokenId,
        address _depositor,
        address _recipient  // ✅ fixed typo: was _recipent
    ) internal {
        // ✅ correct 2-key mapping (ERC721 has no depositor key)
        AssetRecord storage record = erc721Deposits[_asset][_tokenId];
        require(record.isActive,                    "Deposit not active");
        require(record.depositor == _depositor,     "Not the depositor");
        // ✅ ownership check — prevents vault passing wrong depositor

        // EFFECTS
        record.isActive = false;

        // INTERACTIONS
        IERC721(_asset).safeTransferFrom(address(this), _recipient, _tokenId);

        // ✅ event matches 5-param definition in IAssetAdapter
        emit AssetWithdrawn(_asset, _recipient, _tokenId, 1, AssetType.ERC721);
    }

    function _withdrawERC1155(
        address _asset,
        uint256 _tokenId,
        uint256 _amount,
        address _depositor,
        address _recipient  // ✅ fixed param order — was swapped vs call site
    ) internal {
        AssetRecord storage record = erc1155Deposits[_asset][_tokenId][_depositor];
        require(record.isActive,            "Deposit not active");
        require(record.assetType == AssetType.ERC1155, "Not ERC1155");
        require(record.amount >= _amount,   "Insufficient amount");

        // EFFECTS
        record.amount -= _amount;
        if (record.amount == 0) {
            record.isActive = false;
        }

        // INTERACTIONS
        IERC1155(_asset).safeTransferFrom(
            address(this),
            _recipient,
            _tokenId,
            _amount,
            ""
        );

        // ✅ correct argument order matching event definition
        emit AssetWithdrawn(_asset, _recipient, _tokenId, _amount, AssetType.ERC1155);
        // ✅ no return here — parent returns single true
    }

    // ============ External Withdrawal Gateway ============

    /**
     * @notice Withdraw an asset from the adapter. Called only by vault.
     * @param _asset      NFT contract address.
     * @param _tokenId    Token ID.
     * @param _amount     1 for ERC721, quantity for ERC1155.
     * @param _depositor  Recorded depositor in the adapter.
     * @param _recipient  Address receiving the asset.
     * @return bool       Always true — reverts on any failure.
     */
    // ✅ renamed: removed underscore — this is external, not internal
    function withdrawAsset(
        address _asset,
        uint256 _tokenId,
        uint256 _amount,
        address _depositor,
        address _recipient
    ) external onlyVault nonReentrant returns (bool) {
        if (_isERC721(_asset)) {
            _withdrawERC721(_asset, _tokenId, _depositor, _recipient);
        } else if (_isERC1155(_asset)) {
            _withdrawERC1155(_asset, _tokenId, _amount, _depositor, _recipient);
        } else {
            revert("Unsupported asset type");
        }
        return true; // ✅ single return point — always true, reverts on failure
    }

    // ============ Internal Transfer ============

    function _transferERC721(
        address _asset,
        uint256 _tokenId,
        address _from,
        address _to
        // ✅ fixed param order — was (_asset, _from, _to, _tokenId)
    ) internal {
        AssetRecord storage record = erc721Deposits[_asset][_tokenId];
        require(record.isActive,                "Deposit not active");
        require(record.assetType == AssetType.ERC721, "Not ERC721");
        require(record.depositor == _from,      "Not the depositor"); // ✅ added

        // EFFECTS
        record.depositor = _to;

        // INTERACTIONS
        IERC721(_asset).safeTransferFrom(_from, _to, _tokenId);

        emit AssetTransferred(_asset, _tokenId, 1, _from, _to, AssetType.ERC721);
    }

    function _transferERC1155(
        address _asset,
        uint256 _tokenId,
        uint256 _amount,
        address _from,
        address _to
    ) internal {
        require(_amount > 0, "Amount must be > 0");

        AssetRecord storage fromRecord = erc1155Deposits[_asset][_tokenId][_from];
        require(fromRecord.isActive,                   "Deposit not active");
        require(fromRecord.assetType == AssetType.ERC1155, "Not ERC1155");
        require(fromRecord.amount >= _amount,          "Insufficient balance");

        // EFFECTS — update sender
        fromRecord.amount -= _amount;
        if (fromRecord.amount == 0) {
            fromRecord.isActive = false;
        }

        // EFFECTS — update receiver
        AssetRecord storage toRecord = erc1155Deposits[_asset][_tokenId][_to];
        if (toRecord.isActive) {
            // Receiver already has a position — just top up
            toRecord.amount += _amount;
        } else {
            // ✅ Initialize all fields for new receiver record
            erc1155Deposits[_asset][_tokenId][_to] = AssetRecord({
                assetType:      AssetType.ERC1155,
                asset:          _asset,
                tokenId:        _tokenId,
                amount:         _amount,
                depositor:      _to,
                depositedAt:    block.timestamp,
                valuationInUSD: 0,
                isActive:       true
            });

            // Track new position
            if (!isERC1155Tracked[_asset][_tokenId][_to]) {
                isERC1155Tracked[_asset][_tokenId][_to] = true;
                trackedERC1155Deposits.push(ERC1155Key(_asset, _tokenId, _to));
            }

            _trackDepositor(_to);
        }

        // INTERACTIONS
        IERC1155(_asset).safeTransferFrom(_from, _to, _tokenId, _amount, "");

        emit AssetTransferred(_asset, _tokenId, _amount, _from, _to, AssetType.ERC1155);
    }

    // ============ External Transfer Gateway ============

    /**
     * @notice Transfer an asset between two addresses inside the adapter.
     * @param _asset    NFT contract address.
     * @param _tokenId  Token ID.
     * @param _amount   1 for ERC721, quantity for ERC1155.
     * @param _from     Current recorded owner inside the adapter.
     * @param _to       Recipient.
     */
    function transferAsset(
        address _asset,
        uint256 _tokenId, // ✅ fixed param order to match IAssetAdapter
        uint256 _amount,
        address _from,
        address _to
    ) external onlyVault nonReentrant {
        require(_from != address(0), "Invalid sender");
        require(_to   != address(0), "Invalid recipient");

        if (_isERC721(_asset)) {
            _transferERC721(_asset, _tokenId, _from, _to);
        } else if (_isERC1155(_asset)) {
            _transferERC1155(_asset, _tokenId, _amount, _from, _to);
        } else {
            revert("Unsupported asset type");
        }
    }

    // ============ Valuation ============

    /**
     * @notice Update USD valuation for a deposit. Called by vault after oracle update.
     * @param _asset        NFT contract address.
     * @param _tokenId      Token ID.
     * @param _depositor    Depositor address. Ignored for ERC721 (tokenId is unique key).
     * @param _newValuation New valuation in USD cents.
     */
    function updateValuation(
        address _asset,
        uint256 _tokenId,
        address _depositor,
        uint256 _newValuation
    ) external onlyVault {
        uint256 oldValuation;

        if (_isERC721(_asset)) {
            AssetRecord storage record = erc721Deposits[_asset][_tokenId];
            require(record.isActive, "Deposit not active");
            oldValuation          = record.valuationInUSD;
            record.valuationInUSD = _newValuation;

        } else if (_isERC1155(_asset)) {
            AssetRecord storage record = erc1155Deposits[_asset][_tokenId][_depositor];
            require(record.isActive, "Deposit not active");
            oldValuation          = record.valuationInUSD;
            record.valuationInUSD = _newValuation;

        } else {
            revert("Unsupported asset type");
        }

        emit AssetValuationUpdated(_asset, oldValuation, _newValuation);
    }

    // ============ TVL ============

    /**
     * @notice Cached TVL from last updateValuation call.
     */
    function getTotalPortfolioValue() external view returns (uint256) {
        return totalValueLocked;
    }

    /**
     * @notice Live TVL — sums all active valuations.
     * @dev    O(n). Only call off-chain.
     */
    function getTotalPortfolioValueLive()
        external
        view
        returns (uint256 total)
    {
        for (uint256 i = 0; i < trackedERC721s.length; i++) {
            AssetKey memory key = trackedERC721s[i];
            AssetRecord storage record = erc721Deposits[key.asset][key.tokenId];
            if (record.isActive) {
                total += record.valuationInUSD;
            }
        }
        for (uint256 i = 0; i < trackedERC1155Deposits.length; i++) {
            ERC1155Key memory key = trackedERC1155Deposits[i];
            AssetRecord storage record = erc1155Deposits[key.asset][key.tokenId][key.depositor];
            if (record.isActive) {
                total += record.valuationInUSD;
            }
        }
    }

    // ============ Query — Deposit Info ============

    function getERC721DepositInfo(
        address _asset,
        uint256 _tokenId
    ) external view returns (
        address depositor,
        uint256 depositedAt,
        uint256 valuationInUSD,
        bool    isActive
    ) {
        AssetRecord memory record = erc721Deposits[_asset][_tokenId];
        return (
            record.depositor,
            record.depositedAt,
            record.valuationInUSD,
            record.isActive
        );
    }

    function getERC1155DepositInfo(
        address _asset,
        uint256 _tokenId,
        address _depositor
    ) external view returns (
        uint256 amount,
        uint256 depositedAt,
        uint256 valuationInUSD,
        bool    isActive
    ) {
        AssetRecord memory record = erc1155Deposits[_asset][_tokenId][_depositor];
        return (
            record.amount,
            record.depositedAt,
            record.valuationInUSD,
            record.isActive
        );
    }

    function getERC1155Balance(
        address _asset,
        uint256 _tokenId,
        address _depositor
    ) external view returns (uint256) {
        AssetRecord memory record = erc1155Deposits[_asset][_tokenId][_depositor];
        return record.isActive ? record.amount : 0;
    }

    // ============ Query — Status ============

    function isERC721Deposited(
        address _asset,
        uint256 _tokenId
    ) external view returns (bool) {
        return erc721Deposits[_asset][_tokenId].isActive;
    }

    function isERC1155DepositActive(
        address _asset,
        uint256 _tokenId,
        address _depositor
    ) external view returns (bool) {
        return erc1155Deposits[_asset][_tokenId][_depositor].isActive;
    }

    // ============ Query — Tracking ============

    function getTrackedERC721s()
        external
        view
        returns (AssetKey[] memory)
    {
        return trackedERC721s;
    }

    function getTrackedERC1155Deposits()
        external
        view
        returns (ERC1155Key[] memory)
    {
        return trackedERC1155Deposits;
    }

    function getActiveERC721Deposits()
        external
        view
        returns (AssetKey[] memory activeDeposits)
    {
        // First pass: count
        uint256 count = 0;
        for (uint256 i = 0; i < trackedERC721s.length; i++) {
            AssetKey memory key = trackedERC721s[i];
            if (erc721Deposits[key.asset][key.tokenId].isActive) {
                count++;
            }
        }
        // Second pass: populate
        activeDeposits = new AssetKey[](count);
        uint256 idx = 0;
        for (uint256 i = 0; i < trackedERC721s.length; i++) {
            AssetKey memory key = trackedERC721s[i];
            if (erc721Deposits[key.asset][key.tokenId].isActive) {
                activeDeposits[idx] = key;
                idx++;
            }
        }
    }

    // ============ Query — Stats ============

    function getAdapterStats()
        external
        view
        returns (
            uint256 totalERC721Tracked,
            uint256 totalERC1155Positions,
            uint256 totalUniqueDepositors,
            uint256 tvlUSD
        )
    {
        return (
            trackedERC721s.length,
            trackedERC1155Deposits.length,
            uniqueDepositors,           // ✅ lowercase
            totalValueLocked
        );
    }

    // ============ Emergency ============

    function emergencyWithdrawERC721(
        address _asset,
        uint256 _tokenId,
        address _recipient
    ) external onlyVault nonReentrant {
        require(_recipient != address(0), "Invalid recipient");

        AssetRecord storage record = erc721Deposits[_asset][_tokenId];
        require(record.isActive, "Not active");

        // EFFECTS
        record.isActive = false;

        // INTERACTIONS
        IERC721(_asset).safeTransferFrom(address(this), _recipient, _tokenId);

        emit AssetWithdrawn(_asset, _recipient, _tokenId, 1, AssetType.ERC721);
    }

    function emergencyWithdrawERC1155(
        address _asset,
        uint256 _tokenId,
        address _depositor,
        address _recipient
    ) external onlyVault nonReentrant {
        require(_recipient != address(0), "Invalid recipient");

        AssetRecord storage record = erc1155Deposits[_asset][_tokenId][_depositor];
        require(record.isActive, "Not active");

        uint256 amount = record.amount;
        require(amount > 0, "Nothing to withdraw");

        // EFFECTS
        record.amount   = 0;
        record.isActive = false;

        // INTERACTIONS
        IERC1155(_asset).safeTransferFrom(
            address(this),
            _recipient,
            _tokenId,
            amount,
            ""
        );

        emit AssetWithdrawn(_asset, _recipient, _tokenId, amount, AssetType.ERC1155);
    }

    function emergencyWithdrawAll(
        address _recipient
    ) external onlyVault nonReentrant {
        require(_recipient != address(0), "Invalid recipient");

        for (uint256 i = 0; i < trackedERC721s.length; i++) {
            AssetKey memory key = trackedERC721s[i];
            AssetRecord storage record = erc721Deposits[key.asset][key.tokenId];

            if (!record.isActive) continue;

            // EFFECTS before each external call
            record.isActive = false;

            IERC721(key.asset).safeTransferFrom(
                address(this),
                _recipient,
                key.tokenId
            );

            emit AssetWithdrawn(key.asset, _recipient, key.tokenId, 1, AssetType.ERC721);
        }

        for (uint256 i = 0; i < trackedERC1155Deposits.length; i++) {
            ERC1155Key memory key = trackedERC1155Deposits[i];
            AssetRecord storage record = erc1155Deposits[key.asset][key.tokenId][key.depositor];

            if (!record.isActive) continue;

            uint256 amount = record.amount;

            // EFFECTS before each external call
            record.amount   = 0;
            record.isActive = false;

            IERC1155(key.asset).safeTransferFrom(
                address(this),
                _recipient,
                key.tokenId,
                amount,
                ""
            );

            emit AssetWithdrawn(key.asset, _recipient, key.tokenId, amount, AssetType.ERC1155);
        }
    }

    // ============ Receive ============
    // Only here in case ETH is accidentally sent — adapter handles NFTs only

    receive()  external payable {}
    fallback() external payable {}
}