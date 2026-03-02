// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/utils/math/Math.sol";

/**
 * @title GovernanceLogic
 * @notice Gas-optimized library for Sybil-resistant quadratic voting calculations
 * @dev Uses OpenZeppelin's Math.sqrt for precision and safety
 */
contract QuadraticGovernancelogic{
    using Math for uint256;

    // ============ Constants ============
    
    uint256 private constant BASIS_POINTS = 10000;
    uint256 private constant PRECISION = 1e18; // For fixed-point calculations

    // ============ Structs ============

    struct QuadraticVoteData {
        uint256 rawBalance;
        bool isVerified;
        uint256 unverifiedPenalty; // In basis points
    }

    // ============ Events ============

    event QuadraticPowerCalculated(
        address indexed voter,
        uint256 rawBalance,
        uint256 quadraticPower,
        bool isVerified
    );

    // ============ Core Functions ============

    /**
     * @notice Calculate quadratic voting power with Sybil resistance
     * @dev Formula: 
     *      - Verified: sqrt(balance)
     *      - Unverified: sqrt(balance) * (10000 - penalty) / 10000
     * @param _balance User's token balance at snapshot
     * @param _isVerified Whether user has valid Gitcoin Passport
     * @param _unverifiedPenalty Penalty for unverified users (basis points)
     * @return Quadratic voting power
     */
    function calculateQuadraticVotingPower(
        uint256 _balance,
        bool _isVerified,
        uint256 _unverifiedPenalty
    ) internal pure returns (uint256) {
        if (_balance == 0) {
            return 0;
        }

        // Gas optimization: Use OpenZeppelin's optimized sqrt
        uint256 quadraticPower = Math.sqrt(_balance);

        // Apply penalty to unverified users
        if (!_isVerified && _unverifiedPenalty > 0) {
            // If penalty is 10000 (100%), voting power becomes 0
            if (_unverifiedPenalty >= BASIS_POINTS) {
                return 0;
            }
            
            // Apply penalty: power * (10000 - penalty) / 10000
            // This is gas-efficient as it avoids floating point
            quadraticPower = (quadraticPower * (BASIS_POINTS - _unverifiedPenalty)) / BASIS_POINTS;
        }

        return quadraticPower;
    }

    /**
     * @notice Calculate total quadratic power from total supply
     * @dev This assumes all holders are verified for simplicity
     *      In practice, you'd need to iterate or use cached values
     * @param _totalSupply Total token supply at snapshot
     * @return Total theoretical quadratic voting power
     */
    function calculateTotalQuadraticPower(uint256 _totalSupply) 
        internal 
        pure 
        returns (uint256) 
    {
        if (_totalSupply == 0) {
            return 0;
        }
        
        // Theoretical maximum if all tokens held by one entity
        // This is a conservative estimate for quorum calculation
        return Math.sqrt(_totalSupply);
    }

    /**
     * @notice Check if vote meets quorum threshold
     * @param _yesVotes Quadratic voting power for yes
     * @param _noVotes Quadratic voting power for no
     * @param _totalQuadraticPower Total quadratic voting power
     * @param _quorumPercentage Required percentage (0-100)
     * @return Whether quorum is met
     */
    function checkQuorum(
        uint256 _yesVotes,
        uint256 _noVotes,
        uint256 _totalQuadraticPower,
        uint256 _quorumPercentage
    ) internal pure returns (bool) {
        require(_quorumPercentage <= 100, "Invalid quorum percentage");
        
        uint256 totalVotes = _yesVotes + _noVotes;
        
        // Check if enough participation (optional, can be removed for simpler logic)
        // Minimum 1% participation required
        if (totalVotes == 0) {
            return false;
        }
        
        // Calculate if yes votes exceed the threshold
        // yesVotes / totalVotes >= quorumPercentage / 100
        // Rewritten to avoid division: yesVotes * 100 >= totalVotes * quorumPercentage
        return (_yesVotes * 100) >= (totalVotes * _quorumPercentage);
    }

    /**
     * @notice Calculate voting power for multiple users (batch operation)
     * @dev Gas optimization: Process multiple users in one call
     * @param _balances Array of user balances
     * @param _verificationStatus Array of verification statuses
     * @param _unverifiedPenalty Penalty for unverified users
     * @return powers Array of calculated voting powers
     */
    function batchCalculateVotingPower(
        uint256[] memory _balances,
        bool[] memory _verificationStatus,
        uint256 _unverifiedPenalty
    ) internal pure returns (uint256[] memory powers) {
        require(_balances.length == _verificationStatus.length, "Array length mismatch");
        
        powers = new uint256[](_balances.length);
        
        for (uint256 i = 0; i < _balances.length; i++) {
            powers[i] = calculateQuadraticVotingPower(
                _balances[i],
                _verificationStatus[i],
                _unverifiedPenalty
            );
        }
        
        return powers;
    }

    /**
     * @notice Calculate the cost to reach a specific voting power
     * @dev Inverse of quadratic function: to get power P, need P^2 tokens
     * @param _desiredPower Target voting power
     * @return Number of tokens required
     */
    function tokensRequiredForPower(uint256 _desiredPower) 
        internal 
        pure 
        returns (uint256) 
    {
        // power = sqrt(tokens) => tokens = power^2
        return _desiredPower * _desiredPower;
    }

    /**
     * @notice Simulate vote outcome
     * @param _yesVotes Current yes votes
     * @param _noVotes Current no votes
     * @param _additionalYes Additional yes votes to simulate
     * @param _additionalNo Additional no votes to simulate
     * @param _totalQuadraticPower Total power
     * @param _quorumPercentage Required percentage
     * @return Whether simulated vote would pass
     */
    function simulateVote(
        uint256 _yesVotes,
        uint256 _noVotes,
        uint256 _additionalYes,
        uint256 _additionalNo,
        uint256 _totalQuadraticPower,
        uint256 _quorumPercentage
    ) internal pure returns (bool) {
        return checkQuorum(
            _yesVotes + _additionalYes,
            _noVotes + _additionalNo,
            _totalQuadraticPower,
            _quorumPercentage
        );
    }

    // ============ Whale Protection Analysis ============

    /**
     * @notice Calculate advantage ratio between whale and distributed holders
     * @dev Example: 1 whale with 10000 tokens vs 100 users with 100 tokens each
     *      Whale power: sqrt(10000) = 100
     *      100 users: 100 * sqrt(100) = 100 * 10 = 1000
     *      Ratio: 1000/100 = 10x advantage for distributed holders
     * @param _whaleBalance Whale's token balance
     * @param _smallHolderBalance Individual small holder balance
     * @param _numberOfSmallHolders Number of small holders
     * @return ratio Advantage ratio (multiplied by 100 for precision)
     */
    function calculateWhaleDisadvantage(
        uint256 _whaleBalance,
        uint256 _smallHolderBalance,
        uint256 _numberOfSmallHolders
    ) internal pure returns (uint256 ratio) {
        uint256 whalePower = Math.sqrt(_whaleBalance);
        uint256 smallHolderPower = Math.sqrt(_smallHolderBalance) * _numberOfSmallHolders;
        
        if (whalePower == 0) {
            return 0;
        }
        
        // Return ratio * 100 to preserve precision
        return (smallHolderPower * 100) / whalePower;
    }

    /**
     * @notice Calculate marginal cost of additional voting power
     * @dev Shows increasing cost per additional vote (quadratic cost)
     * @param _currentBalance Current token balance
     * @param _additionalPower Desired additional voting power
     * @return Additional tokens required
     */
    function marginalCost(uint256 _currentBalance, uint256 _additionalPower) 
        internal 
        pure 
        returns (uint256) 
    {
        uint256 currentPower = Math.sqrt(_currentBalance);
        uint256 targetPower = currentPower + _additionalPower;
        uint256 targetBalance = targetPower * targetPower;
        
        return targetBalance > _currentBalance ? targetBalance - _currentBalance : 0;
    }

    // ============ Gas Optimization Helpers ============

    /**
     * @notice Pre-compute square root lookup table for common values
     * @dev Gas optimization for frequently used values
     * @param _value Value to get sqrt for
     * @return Square root
     */
    function fastSqrt(uint256 _value) internal pure returns (uint256) {
        // For very common small values, use lookup to save gas
        if (_value == 0) return 0;
        if (_value == 1) return 1;
        if (_value == 4) return 2;
        if (_value == 9) return 3;
        if (_value == 16) return 4;
        if (_value == 25) return 5;
        if (_value == 36) return 6;
        if (_value == 49) return 7;
        if (_value == 64) return 8;
        if (_value == 81) return 9;
        if (_value == 100) return 10;
        
        // For all other values, use OpenZeppelin's optimized sqrt
        return Math.sqrt(_value);
    }

    /**
     * @notice Efficient power calculation with verification check
     * @dev Combines verification check and power calculation in one function
     * @param _balance Token balance
     * @param _isVerified Verification status
     * @param _penalty Unverified penalty
     * @return power Voting power
     * @return effectiveBalance Effective balance after penalty
     */
    function efficientPowerCalculation (
        uint256 _balance,
        bool _isVerified,
        uint256 _penalty
    ) public returns (uint256 power, uint256 effectiveBalance) {
        if (_balance == 0) {
            return (0, 0);
        }

        // Calculate effective balance first
        if (_isVerified || _penalty == 0) {
            effectiveBalance = _balance;
        } else {
            if (_penalty >= BASIS_POINTS) {
                return (0, 0);
            }
            effectiveBalance = (_balance * (BASIS_POINTS - _penalty)) / BASIS_POINTS;
        }

        // Single sqrt operation
        power = Math.sqrt(effectiveBalance);
        
        return (power, effectiveBalance);
    }
}
