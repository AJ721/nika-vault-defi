// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IGitcoinPassportDecoder
 * @notice Interface for Gitcoin Passport on-chain verification
 * @dev This interface allows contracts to verify human-ness scores
 *      Gitcoin Passport uses attestations to provide Sybil resistance
 */
interface IGitcoinPassportDecoder {
    /**
     * @notice Get the passport score for an address
     * @dev Score represents the likelihood that the address belongs to a unique human
     *      Higher scores indicate stronger evidence of uniqueness
     * @param _user Address to check
     * @return score Passport score (typically scaled, e.g., 0-10000)
     */
    function getScore(address _user) external view returns (uint256 score);

    /**
     * @notice Check if an address has a valid passport above threshold
     * @param _user Address to check
     * @param _threshold Minimum score required
     * @return isValid Whether the user meets the threshold
     */
    function isHuman(address _user, uint256 _threshold) 
        external 
        view 
        returns (bool isValid);

    /**
     * @notice Get detailed passport information
     * @param _user Address to check
     * @return score Passport score
     * @return expirationDate When the passport evidence expires
     * @return lastUpdated When the passport was last updated
     */
    function getPassportDetails(address _user) 
        external 
        view 
        returns (
            uint256 score,
            uint256 expirationDate,
            uint256 lastUpdated
        );

    /**
     * @notice Batch check multiple addresses
     * @dev Gas-efficient way to check multiple users
     * @param _users Array of addresses to check
     * @param _threshold Minimum score required
     * @return validity Array of boolean results
     */
    function batchIsHuman(address[] calldata _users, uint256 _threshold)
        external
        view
        returns (bool[] memory validity);

    /**
     * @notice Get the cost (in stamps/attestations) of a user's passport
     * @dev Higher costs indicate more verification steps completed
     * @param _user Address to check
     * @return cost Number of stamps/attestations
     */
    function getPassportCost(address _user) external view returns (uint256 cost);

    /**
     * @notice Check if a specific stamp/attestation exists for user
     * @param _user Address to check
     * @param _stampId Identifier for the stamp type
     * @return exists Whether the user has this stamp
     */
    function hasStamp(address _user, bytes32 _stampId) 
        external 
        view 
        returns (bool exists);

    /**
     * @notice Get all stamp IDs for a user
     * @param _user Address to check
     * @return stampIds Array of stamp identifiers
     */
    function getUserStamps(address _user) 
        external 
        view 
        returns (bytes32[] memory stampIds);

    /**
     * @notice Event emitted when a passport is updated
     * @param user Address of the passport holder
     * @param score New score
     * @param timestamp When the update occurred
     */
    event PassportUpdated(
        address indexed user,
        uint256 score,
        uint256 timestamp
    );

    /**
     * @notice Event emitted when a stamp is added
     * @param user Address of the passport holder
     * @param stampId Identifier of the stamp
     * @param provider Provider of the attestation
     */
    event StampAdded(
        address indexed user,
        bytes32 indexed stampId,
        address provider
    );

    /**
     * @notice Event emitted when a stamp expires or is removed
     * @param user Address of the passport holder
     * @param stampId Identifier of the stamp
     */
    event StampRemoved(
        address indexed user,
        bytes32 indexed stampId
    );
}
