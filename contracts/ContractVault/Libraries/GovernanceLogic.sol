// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title GovernanceLogic
 * @notice Provides gas-optimized quadratic voting power calculations for the NIKA Vault.
 */
library GovernanceLogic {

    struct QuadraticVoteData {
        uint256 snapshotBalance;
        bool    isVerified;
        uint256 unverifiedVotingPenalty; // In basis points (e.g., 2000 = 20%)
    }

    // ============ Voting Power ============

    /**
     * @notice Calculates voting power using struct input.
     * @param _data Struct containing snapshot balance, verification status, penalty.
     */
    function calculateQuadraticVotingPower(
        QuadraticVoteData memory _data
    ) internal pure returns (uint256) {
        return _calcPower(
            _data.snapshotBalance,
            _data.isVerified,
            _data.unverifiedVotingPenalty
        );
    }

    /**
     * @notice Calculates voting power using individual params.
     * @dev    Overload used by FractionalVault.vote() for convenience.
     * @param _snapshotBalance       Token balance at snapshot.
     * @param _isVerified            Whether user passed Gitcoin Passport check.
     * @param _unverifiedPenalty     Penalty in basis points for unverified users.
     */
    function calculateQuadraticVotingPower(
        uint256 _snapshotBalance,
        bool    _isVerified,
        uint256 _unverifiedPenalty
    ) internal pure returns (uint256) {
        return _calcPower(_snapshotBalance, _isVerified, _unverifiedPenalty);
    }

    /**
     * @notice Calculate total theoretical quadratic power for a given supply.
     * @dev    Used by FractionalVault.executeBuyout() to compute quorum denominator.
     * @param _totalSupply Total token supply at snapshot.
     */
    function calculateTotalQuadraticPower(uint256 _totalSupply)
        internal
        pure
        returns (uint256)
    {
        return sqrt(_totalSupply);
    }

    /**
     * @notice Check whether a buyout proposal has passed quorum.
     * @param _yesVotes           Total yes quadratic votes.
     * @param _noVotes            Total no quadratic votes.
     * @param _totalPower         Total possible quadratic power (sqrt of supply).
     * @param _quorumPercentage   Required yes % of total power (e.g. 51).
     */
    function checkQuorum(
        uint256 _yesVotes,
        uint256 _noVotes,
        uint256 _totalPower,
        uint256 _quorumPercentage
    ) internal pure returns (bool) {
        if (_totalPower == 0) return false;

        uint256 totalVotes = _yesVotes + _noVotes;
        if (totalVotes == 0) return false;

        // Yes votes must be >= quorumPercentage% of total quadratic power
        return (_yesVotes * 100) >= (_totalPower * _quorumPercentage);
    }

    // ============ Internal ============

    function _calcPower(
        uint256 _balance,
        bool    _isVerified,
        uint256 _penalty
    ) private pure returns (uint256) {
        if (_balance == 0) return 0;

        uint256 rawPower = sqrt(_balance);

        if (!_isVerified) {
            // Apply penalty: power * (10000 - penaltyBP) / 10000
            return (rawPower * (10000 - _penalty)) / 10000;
        }

        return rawPower;
    }

    /**
     * @dev Gas-optimized Babylonian integer square root.
     */
    function sqrt(uint256 y) internal pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) {
                z = x;
                x = (y / x + x) / 2;
            }
        } else if (y != 0) {
            z = 1;
        }
    }
}
