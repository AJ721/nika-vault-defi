// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./FractionalVault.sol";
import "./IAssetAdapter.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/**
 * @title YieldVault
 * @notice Vault for yield-generating strategies (staking, lending, etc.)
 * @dev Supports multiple yield strategies with automatic compounding
 */
contract YieldVault is FractionalVault {
    using SafeERC20 for IERC20;

    // ============ Structs ============

    struct YieldStrategy {
        address strategyAddress;
        string name;
        string protocol;          // e.g., "Aave", "Compound", "Uniswap"
        uint256 allocatedAmount;
        uint256 earnedYield;
        uint256 apr;              // Annual Percentage Rate in basis points
        bool isActive;
        uint256 lastHarvest;
    }

    struct UserDeposit {
        uint256 principal;
        uint256 shares;
        uint256 depositTime;
        uint256 lastClaim;
        uint256 totalClaimed;
    }

    struct PerformanceMetrics {
        uint256 totalDeposited;
        uint256 totalYieldGenerated;
        uint256 totalWithdrawn;
        uint256 currentAPY;
        uint256 sharpeRatio;      // Risk-adjusted return
    }

    // ============ State Variables ============

    AssetAdapter public assetAdapter;
    
    // Yield strategies
    mapping(uint256 => YieldStrategy) public strategies;
    uint256[] public strategyIds;
    uint256 public nextStrategyId;
    
    // User deposits
    mapping(address => UserDeposit) public userDeposits;
    address[] public depositors;
    
    // Shares
    uint256 public totalShares;
    uint256 public sharePrice; // In wei, scaled by 1e18
    
    // Performance tracking
    PerformanceMetrics public metrics;
    
    // Configuration
    uint256 public performanceFee;     // In basis points
    uint256 public withdrawalFee;      // In basis points
    uint256 public minDepositAmount;
    uint256 public lockPeriod;  
    uint256 public totalValueLocked;       // Minimum lock period in seconds
    
    bool public autoCompoundEnabled;
    uint256 public compoundFrequency;  // In seconds
    uint256 public lastCompound;
    
    // ============ Events ============

    event StrategyAdded(
        uint256 indexed strategyId,
        address indexed strategyAddress,
        string name
    );
    
    event StrategyRemoved(uint256 indexed strategyId);
    
    event YieldHarvested(
        uint256 indexed strategyId,
        uint256 amount,
        uint256 timestamp
    );
    
    event Deposited(
        address indexed user,
        uint256 amount,
        uint256 shares
    );
    
    event Withdrawn(
        address indexed user,
        uint256 amount,
        uint256 shares
    );
    
    event YieldClaimed(
        address indexed user,
        uint256 amount
    );
    
    event Compounded(
        uint256 totalYield,
        uint256 newSharePrice,
        uint256 timestamp
    );

    // ============ Constructor ============

    constructor(
        string memory _name
    ) FractionalVault(VaultType.Yield, _name, "1.0.0") {
        sharePrice = 1e18; // 1:1 initially
        performanceFee = 2000; // 20%
        withdrawalFee = 50;     // 0.5%
        minDepositAmount = 0.01 ether;
        lockPeriod = 0; // No lock by default
        autoCompoundEnabled = true;
        compoundFrequency = 1 days;
    }

    /**
     * @notice Initialize yield vault
     */
    function initialize(
        address _assetAdapter
    ) external onlyRole(VAULT_ADMIN_ROLE) {
        require(vaultStatus == VaultStatus.Inactive, "Already initialized");
        require(_assetAdapter != address(0), "Invalid adapter");

        assetAdapter = AssetAdapter(_assetAdapter);
        authorizedAdapters[_assetAdapter] = true;

        _initializeVault();
    }

// In FractionalVault.sol
function _updateTVL(uint256 newTVL) internal {    
        totalValueLocked = newTVL;
}
    // ============ Strategy Management ============

    /**
     * @notice Add yield strategy
     */
    function addStrategy(
        address _strategyAddress,
        string memory _name,
        string memory _protocol,
        uint256 _expectedAPR
    ) external onlyRole(VAULT_ADMIN_ROLE) returns (uint256) {
        require(_strategyAddress != address(0), "Invalid strategy");

        uint256 strategyId = nextStrategyId++;

        strategies[strategyId] = YieldStrategy({
            strategyAddress: _strategyAddress,
            name: _name,
            protocol: _protocol,
            allocatedAmount: 0,
            earnedYield: 0,
            apr: _expectedAPR,
            isActive: true,
            lastHarvest: block.timestamp
        });

        strategyIds.push(strategyId);

        emit StrategyAdded(strategyId, _strategyAddress, _name);
        return strategyId;
    }

    /**
     * @notice Remove strategy
     */
    function removeStrategy(uint256 _strategyId) 
        external 
        onlyRole(VAULT_ADMIN_ROLE) 
    {
        require(strategies[_strategyId].isActive, "Strategy not active");
        
        strategies[_strategyId].isActive = false;
        
        emit StrategyRemoved(_strategyId);
    }

    /**
     * @notice Allocate funds to strategy
     */
    function allocateToStrategy(
        uint256 _strategyId,
        uint256 _amount
    ) external onlyRole(OPERATOR_ROLE) recordActivity("allocate") {
        require(strategies[_strategyId].isActive, "Strategy not active");
        require(_amount > 0, "Amount must be > 0");

        strategies[_strategyId].allocatedAmount += _amount;
        
        // In production, would actually deploy to strategy contract
        // Example: strategy.deposit(_amount);
    }

    // ============ Deposit/Withdrawal ============

    /**
     * @notice Deposit into yield vault
     */
    function deposit() 
        external 
        payable 
        onlyActive 
        nonReentrant 
        recordActivity("deposit") 
    {
        require(msg.value >= minDepositAmount, "Below minimum deposit");

        // Calculate shares
        uint256 shares;
        if (totalShares == 0) {
            shares = msg.value;
        } else {
            shares = (msg.value * 1e18) / sharePrice;
        }

        // Update user deposit
        UserDeposit storage userDep = userDeposits[msg.sender];
        
        if (userDep.principal == 0) {
            depositors.push(msg.sender);
        }
        
        userDep.principal += msg.value;
        userDep.shares += shares;
        userDep.depositTime = block.timestamp;
        userDep.lastClaim = block.timestamp;

        // Update totals
        totalShares += shares;
        metrics.totalDeposited += msg.value;
        
        _updateTVL(getTotalValueLocked());

        emit Deposited(msg.sender, msg.value, shares);
    }

    /**
     * @notice Withdraw from yield vault
     */
    function withdraw(uint256 _shares) 
        external 
        onlyActive 
        nonReentrant 
        recordActivity("withdraw") 
    {
        UserDeposit storage userDep = userDeposits[msg.sender];
        require(userDep.shares >= _shares, "Insufficient shares");
        require(
            block.timestamp >= userDep.depositTime + lockPeriod,
            "Still in lock period"
        );

        // Calculate withdrawal amount
        uint256 amount = (_shares * sharePrice) / 1e18;
        
        // Apply withdrawal fee
        uint256 fee = (amount * withdrawalFee) / 10000;
        uint256 netAmount = amount - fee;

        // Update user deposit
        userDep.shares -= _shares;
        if (userDep.shares == 0) {
            userDep.principal = 0;
        } else {
            uint256 principalReduction = (userDep.principal * _shares) / (userDep.shares + _shares);
            userDep.principal -= principalReduction;
        }

        // Update totals
        totalShares -= _shares;
        metrics.totalWithdrawn += netAmount;

        // Transfer
        (bool success, ) = msg.sender.call{value: netAmount}("");
        require(success, "Transfer failed");

        // Fee to vault
        if (fee > 0) {
            feeRecipient.call{value: fee}("");
        }

        _updateTVL(getTotalValueLocked());

        emit Withdrawn(msg.sender, netAmount, _shares);
    }

    // ============ Yield Management ============

    /**
     * @notice Harvest yield from strategies
     */
    function harvestYield(uint256 _strategyId) 
        external 
        onlyRole(OPERATOR_ROLE) 
        nonReentrant 
    {
        YieldStrategy storage strategy = strategies[_strategyId];
        require(strategy.isActive, "Strategy not active");

        // In production, would call strategy contract to harvest
        // uint256 harvestedAmount = IStrategy(strategy.strategyAddress).harvest();
        
        // For demo, simulate yield based on APR
        uint256 timeElapsed = block.timestamp - strategy.lastHarvest;
        uint256 simulatedYield = (strategy.allocatedAmount * strategy.apr * timeElapsed) 
                                 / (365 days * 10000);

        strategy.earnedYield += simulatedYield;
        strategy.lastHarvest = block.timestamp;
        
        metrics.totalYieldGenerated += simulatedYield;

        emit YieldHarvested(_strategyId, simulatedYield, block.timestamp);

        // Auto-compound if enabled
        if (autoCompoundEnabled && 
            block.timestamp >= lastCompound + compoundFrequency) {
            _compound();
        }
    }

    /**
     * @notice Compound all earned yield
     */
    function _compound() internal {
        uint256 totalYield = 0;

        // Sum all earned yield
        for (uint256 i = 0; i < strategyIds.length; i++) {
            YieldStrategy storage strategy = strategies[strategyIds[i]];
            if (strategy.isActive) {
                totalYield += strategy.earnedYield;
            }
        }

        if (totalYield == 0) return;

        // Apply performance fee
        uint256 fee = (totalYield * performanceFee) / 10000;
        uint256 netYield = totalYield - fee;

        // Update share price
        if (totalShares > 0) {
            sharePrice = ((getTotalValueLocked() + netYield) * 1e18) / totalShares;
        }

        lastCompound = block.timestamp;

        // Send fee
        if (fee > 0 && feeRecipient != address(0)) {
            (bool success, ) = feeRecipient.call{value: fee}("");
            require(success, "Fee transfer failed");
        }

        emit Compounded(totalYield, sharePrice, block.timestamp);
    }

    /**
     * @notice Manual compound trigger
     */
    function compound() external onlyRole(OPERATOR_ROLE) {
        _compound();
    }

    /**
     * @notice Claim accumulated yield
     */
    function claimYield() 
        external 
        onlyActive 
        nonReentrant 
        recordActivity("claimYield") 
    {
        UserDeposit storage userDep = userDeposits[msg.sender];
        require(userDep.shares > 0, "No deposit");

        // Calculate user's share of yield
        uint256 userValue = (userDep.shares * sharePrice) / 1e18;
        uint256 yield = userValue > userDep.principal 
            ? userValue - userDep.principal 
            : 0;

        require(yield > 0, "No yield to claim");

        // Update tracking
        userDep.totalClaimed += yield;
        userDep.lastClaim = block.timestamp;

        // Transfer yield
        (bool success, ) = msg.sender.call{value: yield}("");
        require(success, "Transfer failed");

        emit YieldClaimed(msg.sender, yield);
    }

    // ============ View Functions ============

    /**
     * @notice Get total value locked
     */
    function getTotalValueLocked() public view override returns (uint256) {
        uint256 total = address(this).balance;
        
        // Add allocated amounts
        for (uint256 i = 0; i < strategyIds.length; i++) {
            if (strategies[strategyIds[i]].isActive) {
                total += strategies[strategyIds[i]].allocatedAmount;
                total += strategies[strategyIds[i]].earnedYield;
            }
        }
        
        return total;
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
        return (
            getTotalValueLocked(),
            strategyIds.length,
            depositors.length,
            getHealthScore()
        );
    }

    /**
     * @notice Get user info
     */
    function getUserInfo(address _user) external view returns (
        uint256 principal,
        uint256 shares,
        uint256 currentValue,
        uint256 totalYield,
        uint256 totalClaimed
    ) {
        UserDeposit memory userDep = userDeposits[_user];
        uint256 value = (userDep.shares * sharePrice) / 1e18;
        uint256 yieldEarned = value > userDep.principal ? value - userDep.principal : 0;
        
        return (
            userDep.principal,
            userDep.shares,
            value,
            yieldEarned,
            userDep.totalClaimed
        );
    }

    /**
     * @notice Get performance metrics
     */
    function getPerformanceMetrics() external view returns (
        uint256 totalDeposited,
        uint256 totalYieldGenerated,
        uint256 totalWithdrawn,
        uint256 currentAPY,
        uint256 currentSharePrice
    ) {
        uint256 apy = _calculateAPY();
        
        return (
            metrics.totalDeposited,
            metrics.totalYieldGenerated,
            metrics.totalWithdrawn,
            apy,
            sharePrice
        );
    }

    /**
     * @notice Calculate current APY
     */
    function _calculateAPY() internal view returns (uint256) {
        if (metrics.totalDeposited == 0) return 0;
        
        // Simplified APY calculation
        uint256 totalYield = metrics.totalYieldGenerated;
        uint256 timeElapsed = block.timestamp - createdAt;
        
        if (timeElapsed == 0) return 0;
        
        uint256 yearlyYield = (totalYield * 365 days) / timeElapsed;
        return (yearlyYield * 10000) / metrics.totalDeposited;
    }

    /**
     * @notice Get strategy info
     */
    function getStrategyInfo(uint256 _strategyId) external view returns (
        address strategyAddress,
        string memory name,
        string memory protocol,
        uint256 allocatedAmount,
        uint256 earnedYield,
        uint256 apr,
        bool isActive
    ) {
        YieldStrategy memory strategy = strategies[_strategyId];
        return (
            strategy.strategyAddress,
            strategy.name,
            strategy.protocol,
            strategy.allocatedAmount,
            strategy.earnedYield,
            strategy.apr,
            strategy.isActive
        );
    }

    /**
     * @notice Get all active strategies
     */
    function getActiveStrategies() external view returns (uint256[] memory) {
        uint256 activeCount = 0;
        
        for (uint256 i = 0; i < strategyIds.length; i++) {
            if (strategies[strategyIds[i]].isActive) {
                activeCount++;
            }
        }
        
        uint256[] memory active = new uint256[](activeCount);
        uint256 index = 0;
        
        for (uint256 i = 0; i < strategyIds.length; i++) {
            if (strategies[strategyIds[i]].isActive) {
                active[index] = strategyIds[i];
                index++;
            }
        }
        
        return active;
    }

    // ============ Configuration ============

    function setPerformanceFee(uint256 _fee) external onlyRole(VAULT_ADMIN_ROLE) {
        require(_fee <= 5000, "Fee too high"); // Max 50%
        performanceFee = _fee;
    }

    function setWithdrawalFee(uint256 _fee) external onlyRole(VAULT_ADMIN_ROLE) {
        require(_fee <= 1000, "Fee too high"); // Max 10%
        withdrawalFee = _fee;
    }

    function setMinDepositAmount(uint256 _amount) external onlyRole(VAULT_ADMIN_ROLE) {
        minDepositAmount = _amount;
    }

    function setLockPeriod(uint256 _period) external onlyRole(VAULT_ADMIN_ROLE) {
        require(_period <= 365 days, "Period too long");
        lockPeriod = _period;
    }

    function setAutoCompound(bool _enabled, uint256 _frequency) 
        external 
        onlyRole(VAULT_ADMIN_ROLE) 
    {
        autoCompoundEnabled = _enabled;
        if (_frequency > 0) {
            compoundFrequency = _frequency;
        }
    }

    // ============ Emergency Withdrawal ============

    function _executeEmergencyWithdrawal() internal override {
        address admin = getRoleMember(DEFAULT_ADMIN_ROLE, 0);
        
        uint256 balance = address(this).balance;
        if (balance > 0) {
            (bool success, ) = admin.call{value: balance}("");
            require(success, "Emergency withdrawal failed");
        }
    }

    receive() external payable override {
        // Accept ETH deposits
    }
}
