'use client'

import { useState } from 'react'
import { useAccount, useReadContract, useWriteContract } from 'wagmi'

export default function TradingInterface() {
  const { address } = useAccount()
  const [isLong, setIsLong] = useState(true)
  const [collateral, setCollateral] = useState('')
  const [leverage, setLeverage] = useState(10)
  const [isLoading, setIsLoading] = useState(false)

  const handleTrade = async () => {
    if (!address || !collateral) return
    
    setIsLoading(true)
    try {
      // This would interact with the PerpHook contract
      console.log('Opening position:', {
        isLong,
        collateral,
        leverage,
        trader: address
      })
      
      // Placeholder for actual contract interaction
      await new Promise(resolve => setTimeout(resolve, 2000))
      
      alert('Position opened successfully!')
    } catch (error) {
      console.error('Error opening position:', error)
      alert('Failed to open position')
    } finally {
      setIsLoading(false)
    }
  }

  return (
    <div className="bg-white rounded-lg shadow p-6">
      <h2 className="text-xl font-semibold mb-6">Open Position</h2>
      
      <div className="space-y-6">
        {/* Long/Short Toggle */}
        <div className="flex rounded-lg overflow-hidden border">
          <button
            onClick={() => setIsLong(true)}
            className={`flex-1 py-3 px-4 font-medium transition-colors ${
              isLong
                ? 'bg-green-500 text-white'
                : 'bg-gray-50 text-gray-700 hover:bg-gray-100'
            }`}
          >
            Long
          </button>
          <button
            onClick={() => setIsLong(false)}
            className={`flex-1 py-3 px-4 font-medium transition-colors ${
              !isLong
                ? 'bg-red-500 text-white'
                : 'bg-gray-50 text-gray-700 hover:bg-gray-100'
            }`}
          >
            Short
          </button>
        </div>

        {/* Collateral Input */}
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-2">
            Collateral Amount (USDC)
          </label>
          <div className="relative">
            <input
              type="number"
              value={collateral}
              onChange={(e) => setCollateral(e.target.value)}
              placeholder="0.00"
              className="w-full px-4 py-3 border border-gray-300 rounded-lg focus:ring-2 focus:ring-blue-500 focus:border-transparent"
            />
            <div className="absolute inset-y-0 right-0 pr-3 flex items-center">
              <span className="text-gray-500 font-medium">USDC</span>
            </div>
          </div>
        </div>

        {/* Leverage Slider */}
        <div>
          <div className="flex justify-between items-center mb-2">
            <label className="text-sm font-medium text-gray-700">
              Leverage
            </label>
            <span className="text-lg font-semibold text-blue-600">
              {leverage}x
            </span>
          </div>
          <input
            type="range"
            min="1"
            max="50"
            value={leverage}
            onChange={(e) => setLeverage(Number(e.target.value))}
            className="w-full h-2 bg-gray-200 rounded-lg appearance-none cursor-pointer"
          />
          <div className="flex justify-between text-xs text-gray-500 mt-1">
            <span>1x</span>
            <span>25x</span>
            <span>50x</span>
          </div>
        </div>

        {/* Position Details */}
        <div className="bg-gray-50 p-4 rounded-lg">
          <h3 className="font-medium text-gray-900 mb-3">Position Details</h3>
          <div className="space-y-2 text-sm">
            <div className="flex justify-between">
              <span className="text-gray-600">Position Size</span>
              <span className="font-mono">
                {collateral && leverage 
                  ? `$${(parseFloat(collateral) * leverage).toLocaleString()}`
                  : '$0.00'
                }
              </span>
            </div>
            <div className="flex justify-between">
              <span className="text-gray-600">Trading Fee (0.1%)</span>
              <span className="font-mono">
                {collateral && leverage 
                  ? `$${(parseFloat(collateral) * leverage * 0.001).toFixed(2)}`
                  : '$0.00'
                }
              </span>
            </div>
            <div className="flex justify-between">
              <span className="text-gray-600">Liquidation Price</span>
              <span className="font-mono text-red-600">
                {collateral && leverage 
                  ? `$${(2345 * (1 - (0.8 / leverage))).toFixed(2)}`
                  : '$0.00'
                }
              </span>
            </div>
          </div>
        </div>

        {/* Submit Button */}
        <button
          onClick={handleTrade}
          disabled={!collateral || isLoading}
          className={`w-full py-4 px-6 rounded-lg font-semibold text-white transition-colors ${
            isLong
              ? 'bg-green-500 hover:bg-green-600'
              : 'bg-red-500 hover:bg-red-600'
          } disabled:bg-gray-300 disabled:cursor-not-allowed`}
        >
          {isLoading ? (
            <div className="flex items-center justify-center space-x-2">
              <div className="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin"></div>
              <span>Opening Position...</span>
            </div>
          ) : (
            `Open ${isLong ? 'Long' : 'Short'} Position`
          )}
        </button>

        {/* Risk Warning */}
        <div className="bg-yellow-50 border border-yellow-200 rounded-lg p-4">
          <div className="flex">
            <div className="flex-shrink-0">
              <span className="text-yellow-400">⚠️</span>
            </div>
            <div className="ml-3">
              <h3 className="text-sm font-medium text-yellow-800">
                Risk Warning
              </h3>
              <div className="mt-2 text-sm text-yellow-700">
                <p>
                  Perpetual trading involves significant risk. You may lose more than your initial investment.
                  High leverage amplifies both potential profits and losses.
                </p>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  )
}