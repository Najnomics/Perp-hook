'use client'

import { useState } from 'react'

// Mock position data for demo
const mockPositions = [
  {
    id: 1,
    pair: 'ETH/USDC',
    side: 'Long',
    size: '$10,000',
    collateral: '$1,000',
    leverage: '10x',
    entryPrice: '$2,345.67',
    markPrice: '$2,389.12',
    pnl: '+$436.50',
    pnlPercent: '+4.37%',
    liquidationPrice: '$1,876.54',
    margin: '12.3%',
    status: 'Open'
  },
  {
    id: 2,
    pair: 'BTC/USDC',
    side: 'Short',
    size: '$5,000',
    collateral: '$500',
    leverage: '10x',
    entryPrice: '$45,234.12',
    markPrice: '$44,987.65',
    pnl: '+$27.30',
    pnlPercent: '+5.46%',
    liquidationPrice: '$49,757.53',
    margin: '15.8%',
    status: 'Open'
  }
]

export default function PositionManager() {
  const [positions, setPositions] = useState(mockPositions)
  const [closingPosition, setClosingPosition] = useState<number | null>(null)

  const handleClosePosition = async (positionId: number) => {
    setClosingPosition(positionId)
    
    try {
      // Simulate closing position
      await new Promise(resolve => setTimeout(resolve, 2000))
      
      setPositions(positions.filter(p => p.id !== positionId))
      alert('Position closed successfully!')
    } catch (error) {
      console.error('Error closing position:', error)
      alert('Failed to close position')
    } finally {
      setClosingPosition(null)
    }
  }

  const getStatusColor = (status: string) => {
    switch (status.toLowerCase()) {
      case 'open':
        return 'bg-green-100 text-green-800'
      case 'closing':
        return 'bg-yellow-100 text-yellow-800'
      case 'closed':
        return 'bg-gray-100 text-gray-800'
      default:
        return 'bg-gray-100 text-gray-800'
    }
  }

  const getSideColor = (side: string) => {
    return side.toLowerCase() === 'long' 
      ? 'text-green-600 font-semibold' 
      : 'text-red-600 font-semibold'
  }

  const getPnlColor = (pnl: string) => {
    return pnl.startsWith('+') 
      ? 'text-green-600 font-semibold' 
      : 'text-red-600 font-semibold'
  }

  return (
    <div className="bg-white rounded-lg shadow">
      <div className="p-6 border-b border-gray-200">
        <div className="flex justify-between items-center">
          <h2 className="text-xl font-semibold">Open Positions</h2>
          <div className="text-sm text-gray-500">
            Total: {positions.length} position{positions.length !== 1 ? 's' : ''}
          </div>
        </div>
      </div>

      {positions.length === 0 ? (
        <div className="p-12 text-center">
          <div className="text-gray-400 text-6xl mb-4">📊</div>
          <h3 className="text-lg font-medium text-gray-900 mb-2">No Open Positions</h3>
          <p className="text-gray-500">
            Open your first position to start trading perpetual swaps.
          </p>
        </div>
      ) : (
        <div className="overflow-x-auto">
          <table className="min-w-full divide-y divide-gray-200">
            <thead className="bg-gray-50">
              <tr>
                <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                  Position
                </th>
                <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                  Size / Collateral
                </th>
                <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                  Entry / Mark Price
                </th>
                <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                  PnL
                </th>
                <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                  Margin / Liquidation
                </th>
                <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                  Status
                </th>
                <th className="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase tracking-wider">
                  Actions
                </th>
              </tr>
            </thead>
            <tbody className="bg-white divide-y divide-gray-200">
              {positions.map((position) => (
                <tr key={position.id} className="hover:bg-gray-50">
                  <td className="px-6 py-4 whitespace-nowrap">
                    <div>
                      <div className="text-sm font-medium text-gray-900">
                        {position.pair}
                      </div>
                      <div className={`text-sm ${getSideColor(position.side)}`}>
                        {position.side} {position.leverage}
                      </div>
                    </div>
                  </td>
                  <td className="px-6 py-4 whitespace-nowrap">
                    <div className="text-sm text-gray-900 font-mono">
                      {position.size}
                    </div>
                    <div className="text-sm text-gray-500 font-mono">
                      {position.collateral}
                    </div>
                  </td>
                  <td className="px-6 py-4 whitespace-nowrap">
                    <div className="text-sm text-gray-900 font-mono">
                      {position.entryPrice}
                    </div>
                    <div className="text-sm text-gray-500 font-mono">
                      {position.markPrice}
                    </div>
                  </td>
                  <td className="px-6 py-4 whitespace-nowrap">
                    <div className={`text-sm font-mono ${getPnlColor(position.pnl)}`}>
                      {position.pnl}
                    </div>
                    <div className={`text-sm font-mono ${getPnlColor(position.pnlPercent)}`}>
                      {position.pnlPercent}
                    </div>
                  </td>
                  <td className="px-6 py-4 whitespace-nowrap">
                    <div className="text-sm text-gray-900 font-mono">
                      {position.margin}
                    </div>
                    <div className="text-sm text-red-600 font-mono">
                      {position.liquidationPrice}
                    </div>
                  </td>
                  <td className="px-6 py-4 whitespace-nowrap">
                    <span className={`inline-flex px-2 py-1 text-xs font-semibold rounded-full ${getStatusColor(position.status)}`}>
                      {position.status}
                    </span>
                  </td>
                  <td className="px-6 py-4 whitespace-nowrap text-sm font-medium">
                    <button
                      onClick={() => handleClosePosition(position.id)}
                      disabled={closingPosition === position.id}
                      className="bg-red-500 hover:bg-red-600 text-white px-4 py-2 rounded-lg transition-colors disabled:bg-gray-300 disabled:cursor-not-allowed"
                    >
                      {closingPosition === position.id ? (
                        <div className="flex items-center space-x-2">
                          <div className="w-4 h-4 border-2 border-white border-t-transparent rounded-full animate-spin"></div>
                          <span>Closing...</span>
                        </div>
                      ) : (
                        'Close'
                      )}
                    </button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {positions.length > 0 && (
        <div className="p-6 border-t border-gray-200 bg-gray-50">
          <div className="grid grid-cols-1 md:grid-cols-3 gap-4 text-center">
            <div>
              <div className="text-sm text-gray-500">Total Position Value</div>
              <div className="text-lg font-semibold text-gray-900">$15,000</div>
            </div>
            <div>
              <div className="text-sm text-gray-500">Total Collateral</div>
              <div className="text-lg font-semibold text-gray-900">$1,500</div>
            </div>
            <div>
              <div className="text-sm text-gray-500">Unrealized PnL</div>
              <div className="text-lg font-semibold text-green-600">+$463.80</div>
            </div>
          </div>
        </div>
      )}
    </div>
  )
}