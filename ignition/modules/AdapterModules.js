const { buildModule } = require("@nomicfoundation/hardhat-ignition/modules");
const FractionalVaultModule = require("./FractionalVaultModule");

module.exports = buildModule("AdaptersModule", (m) => {
  const { vault } = m.useModule(FractionalVaultModule);

  const erc721Adapter = m.contract("ERC721Adapter", [vault]);
  const erc1155Adapter = m.contract("ERC1155Adapter", [vault]);

  return { erc721Adapter, erc1155Adapter };
});