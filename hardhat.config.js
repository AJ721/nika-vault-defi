require("@nomicfoundation/hardhat-toolbox");

/** @type import('hardhat/config').HardhatUserConfig */
module.exports = {
  solidity: {
    version: "0.8.20", // Use a specific version, not a range
    settings: {
      optimizer: {
        enabled: true,
        runs: 200,
      },
    },
  },
};