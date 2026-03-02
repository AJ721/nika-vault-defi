// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./FractionalVault.sol";
import "./ERC721Adapter.sol";
import "./ERC1155Adapter.sol";
import "./IAssetAdapter.sol";

/**
 * @title TreasuryVault
 * @notice Multi-asset treasury vault with diversified holdings
 * @dev Supports ERC20, ERC721, ERC1155, and native currency
 */
contract TreasuryVault is FractionalVault {
    // ============ Structs ============

    struct AllocationTarget {
        string category;         // e.g., "stablecoins", "nfts", "governance"
        uint256 targetPercentage; // In basis points (10000 = 100%)
        uint256 currentPercentage;
        bool isActive;
    }

    struct TreasuryMetrics {
        uint256 totalAssets;
        uint256 totalNFTs;
        uint256 totalERC1155;
        uint256 totalValueUSD;
        uint256 diversificationScore; // 0-100
    }

    // ============ State Variables ============

    ERC721Adapter public nftAdapter;
    ERC1155Adapter public erc1155Adapter;
    AssetAdapter public assetAdapter;

    uint256 public vaultLimit;

    mapping(string => AllocationTarget) public allocationTargets;
    string[] public categories;

    // Mapping from Role => Address => HasRole?
mapping(bytes32 => mapping(address => bool)) private _roles;
   
    uint256 public rebalanceThreshold; // In basis points
    uint256 public lastRebalance;
    
    bool public autoRebalanceEnabled;
    
    // ============ Events ============

    event AdaptersConfigured(
        address indexed nftAdapter,
        address indexed erc1155Adapter,
        address indexed assetAdapter
    );

    event AllocationTargetSet(
        string indexed category,
        uint256 targetPercentage
    );

    event RebalanceExecuted(
        uint256 timestamp,
        uint256 diversificationScore
    );

    event AssetAllocated(
        string indexed category,
        uint256 amount,
        uint256 valueUSD
    );

    // ============ Constructor ============

    constructor(
        string memory _name
    ) FractionalVault(VaultType.Treasury, _name, "1.0.0") {
        rebalanceThreshold = 500; // 5%
        autoRebalanceEnabled = false;
        _setupVaultRoles(msg.sender);
    }

  

    /**
     * @notice Initialize treasury vault with adapters
     */
    function initialize(
        address _nftAdapter,
        address _erc1155Adapter,
        address _assetAdapter
    ) external onlyRole(VAULT_ADMIN_ROLE) {
        require(vaultStatus == VaultStatus.Inactive, "Already initialized");
        require(_nftAdapter != address(0), "Invalid NFT adapter");
        require(_erc1155Adapter != address(0), "Invalid ERC1155 adapter");
        require(_assetAdapter != address(0), "Invalid asset adapter");

        nftAdapter = ERC721Adapter(_nftAdapter);
        erc1155Adapter = ERC1155Adapter(_erc1155Adapter);
        assetAdapter = AssetAdapter(_assetAdapter);

        // Authorize adapters
        authorizedAdapters[_nftAdapter] = true;
        authorizedAdapters[_erc1155Adapter] = true;
        authorizedAdapters[_assetAdapter] = true;

        _initializeVault();

        emit AdaptersConfigured(_nftAdapter, _erc1155Adapter, _assetAdapter);
    }

function setVaultLimit(uint256 _newLimit) public onlyRole(OPERATOR_ROLE) {
    // Now Solidity knows what vaultLimit is!
    vaultLimit = _newLimit;
}
    // ============ Deposit Functions ============

    /**
     * @notice Deposit ERC20 tokens
     */
    function depositERC20(
        address _tokenAddress,
        uint256 _amount,
        uint256 _valuationInUSD,
        string memory _category
    ) external onlyActive nonReentrant recordActivity("depositERC20") {
        assetAdapter.depositAsset(
            _tokenAddress,
            _amount,
            msg.sender,
            _valuationInUSD,
            _category
        );

        _updateAllocation(_category, _valuationInUSD, true);
        _updateTVL(getTotalValueLocked());
    }

    /**
     * @notice Deposit ETH
     */
    function depositETH(
        uint256 _valuationInUSD,
        string memory _category
    ) external payable onlyActive nonReentrant recordActivity("depositETH") {
        assetAdapter.depositETH{value: msg.value}(
            msg.sender,
            _valuationInUSD,
            _category
        );

        _updateAllocation(_category, _valuationInUSD, true);
        _updateTVL(getTotalValueLocked());
    }

    /**
     * @notice Deposit ERC721 NFT
     */
    function depositNFT(
        address _nftContract,
        uint256 _tokenId,
        uint256 _valuation,
        string memory _metadata
    ) external onlyActive nonReentrant recordActivity("depositNFT") {
        nftAdapter.depositNFT(
            _nftContract,
            _tokenId,
            msg.sender,
            _valuation,
            _metadata
        );

        _updateAllocation("nfts", _valuation, true);
        _updateTVL(getTotalValueLocked());
    }

    /**
     * @notice Deposit ERC1155 tokens
     */
    function depositERC1155(
        address _tokenContract,
        uint256 _tokenId,
        uint256 _amount,
        uint256 _valuationPerToken,
        string memory _metadata
    ) external onlyActive nonReentrant recordActivity("depositERC1155") {
        erc1155Adapter.depositToken(
            _tokenContract,
            _tokenId,
            _amount,
            msg.sender,
            _valuationPerToken,
            _metadata
        );

        uint256 totalValue = _amount * _valuationPerToken;
        _updateAllocation("erc1155", totalValue, true);
        _updateTVL(getTotalValueLocked());
    }

    // ============ Withdrawal Functions ============

    /**
     * @notice Withdraw ERC20 tokens
     */
    function withdrawERC20(
        address _tokenAddress,
        uint256 _amount
    ) external onlyActive nonReentrant recordActivity("withdrawERC20") {
        assetAdapter.withdrawAsset(
            _tokenAddress,
            _amount,
            msg.sender,
            msg.sender
        );

        _updateTVL(getTotalValueLocked());
    }

    /**
     * @notice Withdraw ETH
     */
    function withdrawETH(
        uint256 _amount
    ) external onlyActive nonReentrant recordActivity("withdrawETH") {
        assetAdapter.withdrawETH(
            _amount,
            msg.sender,
            payable(msg.sender)
        );

        _updateTVL(getTotalValueLocked());
    }

    /**
     * @notice Withdraw NFT
     */
    function withdrawNFT(
        address _nftContract,
        uint256 _tokenId
    ) external onlyActive nonReentrant recordActivity("withdrawNFT") {
        nftAdapter.withdrawNFT(_nftContract, _tokenId, msg.sender);

        _updateTVL(getTotalValueLocked());
    }

    /**
     * @notice Withdraw ERC1155
     */
    function withdrawERC1155(
        address _tokenContract,
        uint256 _tokenId,
        uint256 _amount
    ) external onlyActive nonReentrant recordActivity("withdrawERC1155") {
        erc1155Adapter.withdrawToken(
            _tokenContract,
            _tokenId,
            _amount,
            msg.sender,
            msg.sender
        );

        _updateTVL(getTotalValueLocked());
    }

    // ============ Allocation Management ============

    /**
     * @notice Set allocation target for category
     */
    function setAllocationTarget(
        string memory _category,
        uint256 _targetPercentage
    ) external onlyRole(VAULT_ADMIN_ROLE) {
        require(_targetPercentage <= 10000, "Invalid percentage");

        if (!allocationTargets[_category].isActive) {
            categories.push(_category);
        }

        allocationTargets[_category] = AllocationTarget({
            category: _category,
            targetPercentage: _targetPercentage,
            currentPercentage: allocationTargets[_category].currentPercentage,
            isActive: true
        });

        emit AllocationTargetSet(_category, _targetPercentage);
    }

    /**
     * @notice Update allocation (internal)
     */
    function _updateAllocation(
        string memory _category,
        uint256 _valueChange,
        bool _isDeposit
    ) internal {
        AllocationTarget storage target = allocationTargets[_category];
        
        uint256 totalValue = getTotalValueLocked();
        if (totalValue == 0) return;

        // Recalculate all percentages
        for (uint256 i = 0; i < categories.length; i++) {
            string memory cat = categories[i];
            AllocationTarget storage catTarget = allocationTargets[cat];
            
            uint256 catValue = _getCategoryValue(cat);
            catTarget.currentPercentage = (catValue * 10000) / totalValue;
        }

        // Check if rebalance needed
        if (autoRebalanceEnabled && _shouldRebalance()) {
            _executeRebalance();
        }
    }

    /**
     * @notice Check if rebalance is needed
     */
    function _shouldRebalance() internal view returns (bool) {
        for (uint256 i = 0; i < categories.length; i++) {
            AllocationTarget storage target = allocationTargets[categories[i]];
            
            if (target.isActive) {
                uint256 diff = target.currentPercentage > target.targetPercentage
                    ? target.currentPercentage - target.targetPercentage
                    : target.targetPercentage - target.currentPercentage;
                
                if (diff > rebalanceThreshold) {
                    return true;
                }
            }
        }
        
        return false;
    }

    /**
     * @notice Execute rebalance
     */
    function _executeRebalance() internal {
        lastRebalance = block.timestamp;
        
        TreasuryMetrics memory metrics = _getTreasuryMetrics();
        
        emit RebalanceExecuted(block.timestamp, metrics.diversificationScore);
    }

    // --- TVL Management Logic ---

    uint256 public lastTotalValueLocked;

    /**
     * @dev Internal function to update the TVL state variable.
     * This is called after every deposit or withdrawal to keep the data fresh.
     */
    function _updateTVL(uint256 _currentTVL) internal {
        lastTotalValueLocked = _currentTVL;
    }

    /**
     * @dev Placeholder for TVL calculation. 
     * If Claude didn't write this, you need it to satisfy the compiler.
     */
    function getTotalValueLocked() public view returns (uint256) {
        // This should ideally sum up all assets in the vault
        // For now, we return the last cached value to allow compilation
        return lastTotalValueLocked;
    }

    /**
     * @notice Manual rebalance trigger
     */
    function triggerRebalance() external onlyRole(OPERATOR_ROLE) {
        require(_shouldRebalance(), "Rebalance not needed");
        _executeRebalance();
    }

    // ============ View Functions ============

    /**
     * @notice Get total value locked
     */
    function getTotalValueLocked() public view override returns (uint256) {
        uint256 assetValue = assetAdapter.getTotalPortfolioValue();
        uint256 nftValue = nftAdapter.getTotalPortfolioValue();
        uint256 erc1155Value = erc1155Adapter.getTotalPortfolioValue();
        
        return assetValue + nftValue + erc1155Value;
    }


function setVaultLimit(uint256 _newLimit) public onlyRole(OPERATOR_ROLE) {
    // Because TreasuryVault IS a FractionalVault, 
    // it already knows what OPERATOR_ROLE and onlyRole are.
    vaultLimit = _newLimit;
}
    /**
     * @notice Get vault metrics
     */
    function getVaultMetrics() external view override returns (
        uint256 tvl,
        uint256 totalAssets,
        uint256 totalUsers,
        uint256 healthScore
    ) {
        TreasuryMetrics memory metrics = _getTreasuryMetrics();
        
        return (
            metrics.totalValueUSD,
            metrics.totalAssets + metrics.totalNFTs + metrics.totalERC1155,
            0, // Would need to track users separately
            getHealthScore()
        );
    }

    /**
     * @notice Get treasury metrics
     */
    function _getTreasuryMetrics() internal view returns (TreasuryMetrics memory) {
        (uint256 assetCount, , uint256 assetValue) = assetAdapter.getAdapterStats();
        (uint256 nftCount, uint256 activeNFTs, , uint256 nftValue) = nftAdapter.getAdapterStats();
        (uint256 erc1155Count, , , uint256 erc1155Value) = erc1155Adapter.getAdapterStats();

        uint256 diversification = _calculateDiversification();

        return TreasuryMetrics({
            totalAssets: assetCount,
            totalNFTs: activeNFTs,
            totalERC1155: erc1155Count,
            totalValueUSD: assetValue + nftValue + erc1155Value,
            diversificationScore: diversification
        });
    }

    /**
     * @notice Calculate diversification score
     */
    function _calculateDiversification() internal view returns (uint256) {
        if (categories.length == 0) return 0;
        
        // Higher score = more diversified
        // Perfect distribution = 100
        uint256 expectedPct = 10000 / categories.length;
        uint256 totalDeviation = 0;
        
        for (uint256 i = 0; i < categories.length; i++) {
            AllocationTarget storage target = allocationTargets[categories[i]];
            if (target.isActive) {
                uint256 deviation = target.currentPercentage > expectedPct
                    ? target.currentPercentage - expectedPct
                    : expectedPct - target.currentPercentage;
                totalDeviation += deviation;
            }
        }
        
        uint256 maxDeviation = 10000;
        uint256 actualDeviation = totalDeviation > maxDeviation ? maxDeviation : totalDeviation;
        
        return 100 - ((actualDeviation * 100) / maxDeviation);
    }

    /**
     * @notice Get category value
     */
    function _getCategoryValue(string memory _category) internal view returns (uint256) {
        // Simplified - would need proper tracking in production
        return 0;
    }

    /**
     * @notice Get allocation status
     */
    function getAllocationStatus() external view returns (
        string[] memory cats,
        uint256[] memory targets,
        uint256[] memory currents
    ) {
        cats = new string[](categories.length);
        targets = new uint256[](categories.length);
        currents = new uint256[](categories.length);
        
        for (uint256 i = 0; i < categories.length; i++) {
            cats[i] = categories[i];
            AllocationTarget storage target = allocationTargets[categories[i]];
            targets[i] = target.targetPercentage;
            currents[i] = target.currentPercentage;
        }
        
        return (cats, targets, currents);
    }

    // ============ Emergency Withdrawal ============

    function _executeEmergencyWithdrawal() internal override {
        // Withdraw all assets to admin
        address admin = getRoleMember(DEFAULT_ADMIN_ROLE, 0);
        
        assetAdapter.emergencyWithdrawAll(payable(admin));
        nftAdapter.emergencyWithdrawAll(admin);
        erc1155Adapter.emergencyWithdrawAll(admin);
    }

    // ============ Configuration ============

    function setRebalanceThreshold(uint256 _threshold) 
        external 
        onlyRole(VAULT_ADMIN_ROLE) 
    {
        require(_threshold <= 5000, "Threshold too high");
        rebalanceThreshold = _threshold;
    }

    function setAutoRebalance(bool _enabled) 
        external 
        onlyRole(VAULT_ADMIN_ROLE) 
    {
        autoRebalanceEnabled = _enabled;
    }

    receive() external payable override {
        // Accept ETH
    }
}
