// scripts/deploy.js
const hre = require("hardhat");

async function main() {
    console.log("🚀 Starting FractionalVault Deployment...\n");

    // ============ Configuration ============
    
    const CONFIG = {
        // Token Configuration
        name: "Fractional Game Asset Token",
        symbol: "FGAT",
        
        // Gitcoin Passport Configuration
        // MAINNET: Use official Gitcoin Passport Decoder address
        // TESTNET: Deploy mock for testing
        gitcoinPassportAddress: process.env.GITCOIN_PASSPORT_ADDRESS || "DEPLOY_MOCK",
        
        // Governance Parameters
        minimumPassportScore: 7500,  // 75% - calibrate based on your user base
        unverifiedVotingPenalty: 9000, // 90% reduction - start conservative
        
        // Optional: Deploy test NFT for demo
        deployTestNFT: process.env.DEPLOY_TEST_NFT === "true",
    };

    console.log("📋 Configuration:");
    console.log(`   Name: ${CONFIG.name}`);
    console.log(`   Symbol: ${CONFIG.symbol}`);
    console.log(`   Min Passport Score: ${CONFIG.minimumPassportScore / 100}%`);
    console.log(`   Unverified Penalty: ${CONFIG.unverifiedVotingPenalty / 100}%\n`);

    // ============ Deploy Gitcoin Passport (if needed) ============
    
    let passportAddress;
    
    if (CONFIG.gitcoinPassportAddress === "DEPLOY_MOCK") {
        console.log("📝 Deploying Mock Gitcoin Passport for testing...");
        const MockPassport = await hre.ethers.getContractFactory("MockGitcoinPassport");
        const passport = await MockPassport.deploy();
        await passport.deployed();
        passportAddress = passport.address;
        console.log(`✅ Mock Passport deployed to: ${passportAddress}\n`);
        
        // Wait for block confirmations
        await passport.deployTransaction.wait(5);
    } else {
        passportAddress = CONFIG.gitcoinPassportAddress;
        console.log(`✅ Using existing Passport at: ${passportAddress}\n`);
    }

    // ============ Deploy FractionalVault ============
    
    console.log("📝 Deploying FractionalVault...");
    const FractionalVault = await hre.ethers.getContractFactory("FractionalVault");
    
    const vault = await FractionalVault.deploy(
        CONFIG.name,
        CONFIG.symbol,
        passportAddress,
        CONFIG.minimumPassportScore,
        CONFIG.unverifiedVotingPenalty
    );
    
    await vault.deployed();
    console.log(`✅ FractionalVault deployed to: ${vault.address}`);
    
    // Wait for block confirmations
    console.log("⏳ Waiting for block confirmations...");
    await vault.deployTransaction.wait(5);
    console.log("✅ Confirmed!\n");

    // ============ Deploy Test NFT (Optional) ============
    
    let nftAddress;
    if (CONFIG.deployTestNFT) {
        console.log("📝 Deploying Test NFT...");
        const MockNFT = await hre.ethers.getContractFactory("MockNFT");
        const nft = await MockNFT.deploy();
        await nft.deployed();
        nftAddress = nft.address;
        console.log(`✅ Test NFT deployed to: ${nftAddress}\n`);
        await nft.deployTransaction.wait(5);
    }

    // ============ Verification ============
    
    console.log("🔍 Verifying deployment...");
    
    // Check vault configuration
    const actualPassport = await vault.gitcoinPassport();
    const actualMinScore = await vault.minimumPassportScore();
    const actualPenalty = await vault.unverifiedVotingPenalty();
    const vaultState = await vault.vaultState();
    
    console.log("\n📊 Deployment Verification:");
    console.log(`   Passport Address: ${actualPassport}`);
    console.log(`   Min Score: ${actualMinScore.toString()}`);
    console.log(`   Penalty: ${actualPenalty.toString()}`);
    console.log(`   Initial State: ${vaultState} (0 = Active)`);
    
    // Verify matches configuration
    if (actualPassport.toLowerCase() !== passportAddress.toLowerCase()) {
        throw new Error("❌ Passport address mismatch!");
    }
    if (actualMinScore.toString() !== CONFIG.minimumPassportScore.toString()) {
        throw new Error("❌ Min score mismatch!");
    }
    if (actualPenalty.toString() !== CONFIG.unverifiedVotingPenalty.toString()) {
        throw new Error("❌ Penalty mismatch!");
    }
    
    console.log("✅ All parameters verified!\n");

    // ============ Etherscan Verification ============
    
    if (hre.network.name !== "hardhat" && hre.network.name !== "localhost") {
        console.log("📝 Verifying contracts on Etherscan...");
        
        try {
            // Verify Vault
            await hre.run("verify:verify", {
                address: vault.address,
                constructorArguments: [
                    CONFIG.name,
                    CONFIG.symbol,
                    passportAddress,
                    CONFIG.minimumPassportScore,
                    CONFIG.unverifiedVotingPenalty
                ],
            });
            console.log("✅ FractionalVault verified on Etherscan\n");
        } catch (error) {
            console.log("⚠️  Etherscan verification failed:", error.message);
            console.log("   You can verify manually later\n");
        }
        
        // Verify Mock Passport if deployed
        if (CONFIG.gitcoinPassportAddress === "DEPLOY_MOCK") {
            try {
                await hre.run("verify:verify", {
                    address: passportAddress,
                    constructorArguments: [],
                });
                console.log("✅ MockPassport verified on Etherscan\n");
            } catch (error) {
                console.log("⚠️  Passport verification skipped\n");
            }
        }
        
        // Verify Test NFT if deployed
        if (CONFIG.deployTestNFT) {
            try {
                await hre.run("verify:verify", {
                    address: nftAddress,
                    constructorArguments: [],
                });
                console.log("✅ Test NFT verified on Etherscan\n");
            } catch (error) {
                console.log("⚠️  NFT verification skipped\n");
            }
        }
    }

    // ============ Save Deployment Info ============
    
    const deploymentInfo = {
        network: hre.network.name,
        chainId: (await hre.ethers.provider.getNetwork()).chainId,
        timestamp: new Date().toISOString(),
        contracts: {
            vault: {
                address: vault.address,
                name: CONFIG.name,
                symbol: CONFIG.symbol,
                passportAddress: passportAddress,
                minScore: CONFIG.minimumPassportScore,
                penalty: CONFIG.unverifiedVotingPenalty,
            },
            ...(CONFIG.gitcoinPassportAddress === "DEPLOY_MOCK" && {
                mockPassport: {
                    address: passportAddress,
                }
            }),
            ...(CONFIG.deployTestNFT && {
                testNFT: {
                    address: nftAddress,
                }
            }),
        },
    };
    
    const fs = require("fs");
    const deploymentPath = `./deployments/${hre.network.name}-${Date.now()}.json`;
    fs.writeFileSync(deploymentPath, JSON.stringify(deploymentInfo, null, 2));
    console.log(`💾 Deployment info saved to: ${deploymentPath}\n`);

    // ============ Next Steps ============
    
    console.log("🎉 Deployment Complete!\n");
    console.log("📋 Next Steps:");
    console.log("   1. Save contract addresses securely");
    console.log("   2. Transfer ownership to multi-sig (if production)");
    console.log("   3. Set up monitoring and alerts");
    console.log("   4. Calibrate passport score based on user testing");
    console.log("   5. Perform security audit before mainnet");
    console.log("\n🔗 Contract Addresses:");
    console.log(`   Vault: ${vault.address}`);
    console.log(`   Passport: ${passportAddress}`);
    if (nftAddress) {
        console.log(`   Test NFT: ${nftAddress}`);
    }
    console.log("\n📖 Documentation: See README.md for usage examples");
    console.log("🔒 Security: Review SECURITY.md before production deployment");
}

main()
    .then(() => process.exit(0))
    .catch((error) => {
        console.error("❌ Deployment failed:", error);
        process.exit(1);
    });
