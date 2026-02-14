#!/bin/bash

# PerpHook Dependency Setup Script
# This script ensures the correct versions of Uniswap v4 dependencies are installed

echo "🔧 Setting up PerpHook dependencies..."

# Install Foundry dependencies
echo "📦 Installing forge dependencies..."
forge install

# Set specific commit for v4-core
echo "🎯 Setting v4-core to commit 3779387..."
cd lib/v4-core
git fetch origin
git checkout 3779387 2>/dev/null || git checkout 37793877b56e45c0f52ff48e1b2d46b52b3b99a9 2>/dev/null || echo "⚠️  Commit not found, using current version"
cd ../..

# Set specific commit for v4-periphery  
echo "🎯 Setting v4-periphery to commit 3779387..."
cd lib/v4-periphery
git fetch origin
git checkout 3779387 2>/dev/null || git checkout 37793877b56e45c0f52ff48e1b2d46b52b3b99a9 2>/dev/null || echo "⚠️  Commit not found, using current version"
cd ../..

# Verify installations
echo "✅ Verifying installations..."
if [ -d "lib/v4-core" ]; then
    echo "✓ v4-core installed"
    cd lib/v4-core && git log --oneline -1 && cd ../..
else
    echo "❌ v4-core not found"
fi

if [ -d "lib/v4-periphery" ]; then
    echo "✓ v4-periphery installed"
    cd lib/v4-periphery && git log --oneline -1 && cd ../..
else
    echo "❌ v4-periphery not found"
fi

if [ -d "lib/forge-std" ]; then
    echo "✓ forge-std installed"
else
    echo "❌ forge-std not found"
fi

if [ -d "lib/uniswap-hooks" ]; then
    echo "✓ uniswap-hooks installed"
else
    echo "❌ uniswap-hooks not found"
fi

# Build the project
echo "🔨 Building project..."
forge build

if [ $? -eq 0 ]; then
    echo "🎉 Setup completed successfully!"
    echo ""
    echo "📋 Next steps:"
    echo "1. Run tests: forge test"
    echo "2. Deploy: forge script script/Deploy.s.sol"
    echo "3. See README.md for more information"
else
    echo "❌ Build failed. Please check the error messages above."
    exit 1
fi