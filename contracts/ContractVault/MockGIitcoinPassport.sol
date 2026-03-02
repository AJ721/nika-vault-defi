// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./IGitcoinPassportDecoder.sol";

/**
 * @title MockGitcoinPassport
 * @notice Mock implementation for testing Gitcoin Passport integration
 * @dev DO NOT USE IN PRODUCTION - This is for testing only
 */
contract MockGitcoinPassport is IGitcoinPassportDecoder {
    mapping(address => uint256) private scores;
    mapping(address => uint256) private expirations;
    mapping(address => uint256) private lastUpdates;
    mapping(address => bytes32[]) private userStamps;
    mapping(address => mapping(bytes32 => bool)) private hasStampMapping;

    // ============ Admin Functions ============

    function setScore(address _user, uint256 _score) external {
        scores[_user] = _score;
        lastUpdates[_user] = block.timestamp;
        expirations[_user] = block.timestamp + 365 days;
        emit PassportUpdated(_user, _score, block.timestamp);
    }

    function addStamp(address _user, bytes32 _stampId) external {
        if (!hasStampMapping[_user][_stampId]) {
            userStamps[_user].push(_stampId);
            hasStampMapping[_user][_stampId] = true;
            emit StampAdded(_user, _stampId, msg.sender);
        }
    }

    function removeStamp(address _user, bytes32 _stampId) external {
        if (hasStampMapping[_user][_stampId]) {
            hasStampMapping[_user][_stampId] = false;
            emit StampRemoved(_user, _stampId);
            
            // Remove from array (gas inefficient but ok for testing)
            bytes32[] storage stamps = userStamps[_user];
            for (uint256 i = 0; i < stamps.length; i++) {
                if (stamps[i] == _stampId) {
                    stamps[i] = stamps[stamps.length - 1];
                    stamps.pop();
                    break;
                }
            }
        }
    }

    // ============ Interface Implementation ============

    function getScore(address _user) external view override returns (uint256) {
        return scores[_user];
    }

    function isHuman(address _user, uint256 _threshold) 
        external 
        view 
        override 
        returns (bool) 
    {
        return scores[_user] >= _threshold && block.timestamp < expirations[_user];
    }

    function getPassportDetails(address _user) 
        external 
        view 
        override 
        returns (uint256 score, uint256 expirationDate, uint256 lastUpdated) 
    {
        return (scores[_user], expirations[_user], lastUpdates[_user]);
    }

    function batchIsHuman(address[] calldata _users, uint256 _threshold)
        external
        view
        override
        returns (bool[] memory validity)
    {
        validity = new bool[](_users.length);
        for (uint256 i = 0; i < _users.length; i++) {
            validity[i] = scores[_users[i]] >= _threshold && 
                         block.timestamp < expirations[_users[i]];
        }
        return validity;
    }

    function getPassportCost(address _user) 
        external 
        view 
        override 
        returns (uint256) 
    {
        return userStamps[_user].length;
    }

    function hasStamp(address _user, bytes32 _stampId) 
        external 
        view 
        override 
        returns (bool) 
    {
        return hasStampMapping[_user][_stampId];
    }

    function getUserStamps(address _user) 
        external 
        view 
        override 
        returns (bytes32[] memory) 
    {
        return userStamps[_user];
    }
}
